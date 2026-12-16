import Foundation

/// A push as the relay delivers it, from the notification's user info:
///
///     p  the encrypted body, base64
///     e  its content encoding, "aes128gcm" or "aesgcm"
///     k  for aesgcm: the server's public key, base64url
///     s  for aesgcm: the salt, base64url
///     x  the subscription id the app put at the end of the endpoint
public struct RelayedPush: Sendable, Equatable {
	public let body: Data
	public let encoding: String
	public let serverKey: Data?
	public let salt: Data?
	public let subscriptionID: String?

	public init?(userInfo: [AnyHashable: Any]) {
		guard let body = (userInfo["p"] as? String).flatMap({ Data(base64Encoded: $0) }),
			let encoding = userInfo["e"] as? String else {
			return nil
		}
		self.body = body
		self.encoding = encoding
		self.serverKey = (userInfo["k"] as? String).flatMap(Self.base64URL)
		self.salt = (userInfo["s"] as? String).flatMap(Self.base64URL)
		self.subscriptionID = userInfo["x"] as? String
	}

	static func base64URL(_ text: String) -> Data? {
		var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
		base64 = base64.replacingOccurrences(of: "=", with: "")
		base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
		return Data(base64Encoded: base64)
	}
}

/// What Mastodon puts in a push, once decrypted: the notification already
/// written out in the account's language.
public struct MastodonPush: Decodable, Sendable, Equatable {
	public let notificationID: String
	public let notificationType: String
	/// "Amet favourited your post".
	public let title: String
	/// The post's text, shortened, or the follower's bio.
	public let body: String
	public let preferredLocale: String?

	private enum CodingKeys: String, CodingKey {
		case notificationID = "notification_id"
		case notificationType = "notification_type"
		case title, body
		case preferredLocale = "preferred_locale"
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		if let number = try? container.decode(Int.self, forKey: .notificationID) {
			notificationID = String(number)
		} else {
			notificationID = try container.decode(String.self, forKey: .notificationID)
		}
		notificationType = (try? container.decode(String.self, forKey: .notificationType)) ?? ""
		title = try container.decode(String.self, forKey: .title)
		body = (try? container.decode(String.self, forKey: .body)) ?? ""
		preferredLocale = try? container.decodeIfPresent(String.self, forKey: .preferredLocale)
	}

	/// Notification categories, which decide the actions a notification
	/// offers (the app registers them).
	public enum Category {
		/// Reply, favourite, boost.
		public static let post = "post"
		/// Follow back.
		public static let follow = "follow"
		/// Accept, decline.
		public static let followRequest = "followRequest"
	}

	/// The category for this kind of notification; nil for kinds with no
	/// actions (your own post favourited or boosted, a poll ended).
	public var category: String? {
		switch notificationType {
		case "mention", "status", "quote": Category.post
		case "follow": Category.follow
		case "follow_request": Category.followRequest
		default: nil
		}
	}

	public static func decode(_ data: Data) throws -> MastodonPush {
		try JSONDecoder().decode(MastodonPush.self, from: data)
	}
}
