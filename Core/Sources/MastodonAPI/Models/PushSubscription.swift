import Foundation

/// The kinds of notification a push subscription can deliver
/// (`data[alerts][…]`). Open like the notification types themselves:
/// servers add kinds (`quote` came with 4.5).
public struct PushAlert: RawRepresentable, Hashable, Sendable, Codable {
	public let rawValue: String

	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	public static let mention = PushAlert(rawValue: "mention")
	public static let quote = PushAlert(rawValue: "quote")
	/// A post from someone you asked to be notified about.
	public static let status = PushAlert(rawValue: "status")
	public static let reblog = PushAlert(rawValue: "reblog")
	public static let follow = PushAlert(rawValue: "follow")
	public static let followRequest = PushAlert(rawValue: "follow_request")
	public static let favourite = PushAlert(rawValue: "favourite")
	public static let poll = PushAlert(rawValue: "poll")
	/// A post you interacted with was edited.
	public static let update = PushAlert(rawValue: "update")
	public static let quotedUpdate = PushAlert(rawValue: "quoted_update")
}

/// Whose actions cause a push (`data[policy]`).
public enum PushPolicy: String, Sendable, Codable, CaseIterable {
	case all
	case followed
	case follower
	case none
}

/// The push subscription of the access token used: each token has at most
/// one, and subscribing again replaces it.
public struct PushSubscription: Decodable, Sendable, Equatable {
	public let id: String
	public let endpoint: URL
	/// The kinds that push, from the `alerts` object (only those set to true).
	public let alerts: Set<PushAlert>
	public let policy: PushPolicy?
	/// Mastodon 4.4+: whether it's encrypted as RFC 8291 says (`aes128gcm`)
	/// rather than the older draft (`aesgcm`).
	public let standard: Bool?

	public init(id: String, endpoint: URL, alerts: Set<PushAlert>, policy: PushPolicy?, standard: Bool?) {
		self.id = id
		self.endpoint = endpoint
		self.alerts = alerts
		self.policy = policy
		self.standard = standard
	}

	private enum CodingKeys: String, CodingKey {
		case id, endpoint, alerts, policy, standard
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		// Older servers send the id as a number.
		if let number = try? container.decode(Int.self, forKey: .id) {
			id = String(number)
		} else {
			id = try container.decode(String.self, forKey: .id)
		}
		endpoint = try container.decode(URL.self, forKey: .endpoint)
		let flags = (try? container.decode([String: Bool].self, forKey: .alerts)) ?? [:]
		alerts = Set(flags.filter(\.value).map { PushAlert(rawValue: $0.key) })
		policy = try? container.decodeIfPresent(PushPolicy.self, forKey: .policy)
		standard = try? container.decodeIfPresent(Bool.self, forKey: .standard)
	}
}

/// What to subscribe with: where the server sends pushes, the keys it
/// encrypts them for, and what to send.
public struct PushSubscriptionRequest: Sendable, Equatable {
	public var endpoint: URL
	/// The device's P-256 public key, uncompressed (65 bytes).
	public var publicKey: Data
	/// 16 random bytes.
	public var authSecret: Data
	public var alerts: Set<PushAlert>
	public var policy: PushPolicy

	public init(endpoint: URL, publicKey: Data, authSecret: Data, alerts: Set<PushAlert>, policy: PushPolicy) {
		self.endpoint = endpoint
		self.publicKey = publicKey
		self.authSecret = authSecret
		self.alerts = alerts
		self.policy = policy
	}

	var formFields: [(String, String)] {
		[
			("subscription[endpoint]", endpoint.absoluteString),
			("subscription[keys][p256dh]", Base64URL.encode(publicKey)),
			("subscription[keys][auth]", Base64URL.encode(authSecret)),
			// RFC 8291 encryption on 4.4+; older servers ignore it and use
			// the draft, which the app reads too.
			("subscription[standard]", "true"),
		] + PushSubscriptionRequest.dataFields(alerts: alerts, policy: policy)
	}

	/// Every known kind is sent, switched on or off, so a kind turned off
	/// really goes off.
	static func dataFields(alerts: Set<PushAlert>, policy: PushPolicy) -> [(String, String)] {
		let known: [PushAlert] = [.mention, .quote, .status, .reblog, .follow, .followRequest, .favourite, .poll, .update, .quotedUpdate]
		let all = known + alerts.filter { !known.contains($0) }.sorted { $0.rawValue < $1.rawValue }
		return all.map { ("data[alerts][\($0.rawValue)]", alerts.contains($0) ? "true" : "false") } + [("data[policy]", policy.rawValue)]
	}
}

/// Base64 with the URL alphabet and no padding, as Web Push keys are written.
public enum Base64URL {
	public static func encode(_ data: Data) -> String {
		data.base64EncodedString()
			.replacingOccurrences(of: "+", with: "-")
			.replacingOccurrences(of: "/", with: "_")
			.replacingOccurrences(of: "=", with: "")
	}

	/// Also takes the standard alphabet and padding.
	public static func decode(_ text: String) -> Data? {
		var base64 = text.trimmingCharacters(in: .whitespaces)
			.replacingOccurrences(of: "-", with: "+")
			.replacingOccurrences(of: "_", with: "/")
		base64 = base64.replacingOccurrences(of: "=", with: "")
		base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
		return Data(base64Encoded: base64)
	}
}
