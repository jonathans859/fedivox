import Foundation
import MastodonAPI
import Observation

/// Where the relay takes pushes for this app:
/// `<relay>/relay-to/<bundle id>/<production|development>/<device token>/<subscription id>`.
/// The subscription id comes back with each push, so the extension knows
/// which keys decrypt it.
public struct PushEndpoint: Sendable, Equatable {
	public let relay: URL
	public let topic: String
	public let production: Bool

	public init(relay: URL, topic: String, production: Bool) {
		self.relay = relay
		self.topic = topic
		self.production = production
	}

	public func url(deviceToken: String, subscriptionID: String) -> URL {
		relay
			.appending(path: "relay-to")
			.appending(path: topic)
			.appending(path: production ? "production" : "development")
			.appending(path: deviceToken)
			.appending(path: subscriptionID)
	}

	/// The subscription id at the end of one of our endpoints; nil for any
	/// other address.
	public func subscriptionID(in endpoint: URL) -> String? {
		let base = relay.appending(path: "relay-to").appending(path: topic).absoluteString + "/"
		guard endpoint.absoluteString.hasPrefix(base) else {
			return nil
		}
		let rest = endpoint.absoluteString.dropFirst(base.count).split(separator: "/")
		return rest.count == 3 ? String(rest[2]) : nil
	}

	/// A new random subscription id: 16 hex characters.
	public static func newSubscriptionID() -> String {
		var generator = SystemRandomNumberGenerator()
		return (0..<8).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
	}
}

/// Push notifications for one signed-in account: whether they're on, which
/// kinds, and from whom. The server keeps the subscription (one per login),
/// so it's read from there rather than stored.
@MainActor
@Observable
public final class PushModel {
	public enum Phase: Equatable, Sendable {
		case loading
		case off
		case on
	}

	public struct Services: Sendable {
		public var current: @Sendable () async throws -> PushSubscription?
		public var subscribe: @Sendable (PushSubscriptionRequest) async throws -> PushSubscription
		public var update: @Sendable (Set<PushAlert>, PushPolicy) async throws -> PushSubscription
		public var unsubscribe: @Sendable () async throws -> Void
		/// Asks for permission if needed, registers with Apple, and answers
		/// the device token in hex. Throws `PushPermissionDenied` when the
		/// person said no.
		public var deviceToken: @Sendable () async throws -> String
		/// Makes and keeps the keys for a subscription id; answers the
		/// public key and the auth secret.
		public var makeKeys: @Sendable (String) throws -> (publicKey: Data, authSecret: Data)
		public var removeKeys: @Sendable (String) -> Void
		public var hasKeys: @Sendable (String) -> Bool

		public init(
			current: @escaping @Sendable () async throws -> PushSubscription?,
			subscribe: @escaping @Sendable (PushSubscriptionRequest) async throws -> PushSubscription,
			update: @escaping @Sendable (Set<PushAlert>, PushPolicy) async throws -> PushSubscription,
			unsubscribe: @escaping @Sendable () async throws -> Void,
			deviceToken: @escaping @Sendable () async throws -> String,
			makeKeys: @escaping @Sendable (String) throws -> (publicKey: Data, authSecret: Data),
			removeKeys: @escaping @Sendable (String) -> Void,
			hasKeys: @escaping @Sendable (String) -> Bool
		) {
			self.current = current
			self.subscribe = subscribe
			self.update = update
			self.unsubscribe = unsubscribe
			self.deviceToken = deviceToken
			self.makeKeys = makeKeys
			self.removeKeys = removeKeys
			self.hasKeys = hasKeys
		}
	}

	/// What a new subscription delivers: everything aimed at you, not
	/// edits or new posts from people you follow.
	public static let defaultAlerts: Set<PushAlert> = [.mention, .quote, .reblog, .follow, .followRequest, .favourite, .poll]

	/// The kinds offered as switches, in this order.
	public static let kinds: [PushAlert] = [.mention, .quote, .reblog, .favourite, .follow, .followRequest, .poll, .status, .update]

	public private(set) var phase: Phase = .loading
	public private(set) var alerts: Set<PushAlert> = PushModel.defaultAlerts
	public private(set) var policy: PushPolicy = .all
	/// Turning on or off, or saving a change.
	public private(set) var working = false
	/// Why the last change didn't happen, until the next one.
	public private(set) var problem: String?
	/// The problem is that notifications are off in the Settings app.
	public private(set) var permissionDenied = false

	private let endpoint: PushEndpoint
	private let services: Services
	private var subscriptionID: String?

	public init(endpoint: PushEndpoint, services: Services) {
		self.endpoint = endpoint
		self.services = services
	}

	/// Reads the subscription from the server. When it's on but points at
	/// an old device token (a restored phone), somewhere else, or keys this
	/// device doesn't have, subscribes again for this device.
	public func load() async {
		do {
			guard let subscription = try await services.current() else {
				phase = .off
				return
			}
			show(subscription)
			phase = .on
			let token = try await services.deviceToken()
			guard let id = subscriptionID, services.hasKeys(id),
				subscription.endpoint == endpoint.url(deviceToken: token, subscriptionID: id) else {
				try await subscribe(token: token)
				return
			}
		} catch {
			if phase == .loading {
				phase = .off
			}
			fail(error)
		}
	}

	public func setOn(_ on: Bool) async {
		guard !working else { return }
		working = true
		problem = nil
		permissionDenied = false
		defer { working = false }
		do {
			if on {
				try await subscribe(token: try await services.deviceToken())
				phase = .on
			} else {
				try await services.unsubscribe()
				if let subscriptionID {
					services.removeKeys(subscriptionID)
				}
				subscriptionID = nil
				phase = .off
			}
		} catch {
			fail(error)
		}
	}

	public func setAlert(_ alert: PushAlert, on: Bool) async {
		var changed = alerts
		if on {
			changed.insert(alert)
		} else {
			changed.remove(alert)
		}
		await save(alerts: changed, policy: policy)
	}

	public func setPolicy(_ policy: PushPolicy) async {
		await save(alerts: alerts, policy: policy)
	}

	private func save(alerts newAlerts: Set<PushAlert>, policy newPolicy: PushPolicy) async {
		let (oldAlerts, oldPolicy) = (alerts, policy)
		// Shown at once; put back if the server refuses.
		alerts = newAlerts
		policy = newPolicy
		problem = nil
		guard phase == .on else { return }
		working = true
		defer { working = false }
		do {
			show(try await services.update(newAlerts, newPolicy))
		} catch {
			alerts = oldAlerts
			policy = oldPolicy
			fail(error)
		}
	}

	private func subscribe(token: String) async throws {
		let id = PushEndpoint.newSubscriptionID()
		let keys = try services.makeKeys(id)
		let request = PushSubscriptionRequest(
			endpoint: endpoint.url(deviceToken: token, subscriptionID: id),
			publicKey: keys.publicKey,
			authSecret: keys.authSecret,
			alerts: alerts,
			policy: policy
		)
		let subscription: PushSubscription
		do {
			subscription = try await services.subscribe(request)
		} catch {
			services.removeKeys(id)
			throw error
		}
		// The old subscription's keys aren't needed any more.
		if let old = subscriptionID, old != id {
			services.removeKeys(old)
		}
		show(subscription)
		subscriptionID = id
	}

	private func show(_ subscription: PushSubscription) {
		alerts = subscription.alerts
		policy = subscription.policy ?? .all
		subscriptionID = endpoint.subscriptionID(in: subscription.endpoint)
	}

	private func fail(_ error: Error) {
		problem = Self.message(for: error)
		permissionDenied = error is PushPermissionDenied
	}

	/// The switch for a kind of notification.
	public static func title(for alert: PushAlert) -> String {
		switch alert {
		case .mention: "Mentions"
		case .quote: "Quotes of your posts"
		case .reblog: "Boosts"
		case .favourite: "Favourites"
		case .follow: "New followers"
		case .followRequest: "Follow requests"
		case .poll: "Polls that ended"
		case .status: "Posts from people you get notified about"
		case .update: "Edits to posts you boosted"
		default: alert.rawValue
		}
	}

	/// Whose actions notify.
	public static func title(for policy: PushPolicy) -> String {
		switch policy {
		case .all: "Everyone"
		case .followed: "People you follow"
		case .follower: "Your followers"
		case .none: "Nobody"
		}
	}

	static func message(for error: Error) -> String {
		switch error {
		case is PushPermissionDenied:
			return "Notifications are turned off for \(AppInfo.displayName) in the Settings app."
		case MastodonError.forbidden:
			return "This login can't receive push notifications. Sign out and sign in again."
		case let error as MastodonError:
			return error.message
		default:
			return "Push notifications couldn't be set up. Try again later."
		}
	}
}

/// The person didn't allow notifications.
public struct PushPermissionDenied: Error {
	public init() {}
}
