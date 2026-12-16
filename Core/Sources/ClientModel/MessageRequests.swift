import Foundation
import MastodonAPI
import Observation

/// Notifications your server held back, one request per person: accepting
/// or dismissing them, and choosing whose notifications are held back.
@MainActor
@Observable
public final class MessageRequests {
	public private(set) var requests: [NotificationRequest] = []
	public private(set) var policy: NotificationPolicy?
	public private(set) var phase: FilterManager.Phase = .loading
	private let client: MastodonClient

	public init(client: MastodonClient) {
		self.client = client
	}

	public func load() async {
		do {
			async let requests = client.notificationRequests()
			async let policy = client.notificationPolicy()
			self.requests = try await requests
			self.policy = try? await policy
			phase = .loaded
		} catch is CancellationError {
		} catch {
			phase = .failed(FilterManager.message(error))
		}
	}

	/// "Alice, @alice@example.social, 3 notifications. Latest: Hi there."
	public static func summary(of request: NotificationRequest, settings: TextSettings = .default, text: (Status) -> String) -> String {
		let account = request.account
		let name = SpokenText.name(of: account, settings: settings)
		let count = request.notificationsCount == 1 ? "1 notification" : "\(request.notificationsCount.formatted()) notifications"
		var line = "\(name), @\(account.acct), \(count)."
		if let status = request.lastStatus {
			let latest = text(status).trimmingCharacters(in: .whitespacesAndNewlines)
			if !latest.isEmpty {
				line += " Latest: \(latest)"
			}
		}
		return line
	}

	/// Answers what to say.
	public func accept(_ request: NotificationRequest) async -> String {
		do {
			try await client.acceptRequest(id: request.id)
			requests.removeAll { $0.id == request.id }
			return "Accepted. Their notifications come through now."
		} catch {
			return "Couldn't accept it. \(FilterManager.message(error))"
		}
	}

	public func dismiss(_ request: NotificationRequest) async -> String {
		do {
			try await client.dismissRequest(id: request.id)
			requests.removeAll { $0.id == request.id }
			return "Dismissed."
		} catch {
			return "Couldn't dismiss it. \(FilterManager.message(error))"
		}
	}

	/// Changes how one group is handled; answers why it failed, or nil.
	public func set(_ group: NotificationPolicy.Group, to handling: NotificationPolicy.Handling) async -> String? {
		do {
			policy = try await client.setNotificationPolicy(group, to: handling)
			return nil
		} catch {
			return "Couldn't change it. \(FilterManager.message(error))"
		}
	}

	public static let handlings: [NotificationPolicy.Handling] = [.accept, .filter, .drop]

	public static func name(_ handling: NotificationPolicy.Handling) -> String {
		switch handling {
		case .accept: "Show"
		case .filter: "Hold as requests"
		case .drop: "Ignore"
		default: handling.rawValue.capitalized
		}
	}

	public static func name(_ group: NotificationPolicy.Group) -> String {
		switch group {
		case .notFollowing: "People you don't follow"
		case .notFollowers: "People who don't follow you"
		case .newAccounts: "New accounts"
		case .privateMentions: "Unsolicited private mentions"
		case .limitedAccounts: "Moderated accounts"
		}
	}
}
