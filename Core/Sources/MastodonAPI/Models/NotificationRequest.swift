import Foundation

/// Notifications from one account that your policy held back (Mastodon
/// 4.3 and later): a message request.
public struct NotificationRequest: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var updatedAt: Date?
	public var account: Account
	/// How many are held back. The server sends it as a string.
	public var notificationsCount: Int
	public var lastStatus: Status?

	enum CodingKeys: String, CodingKey {
		case id, updatedAt, account, notificationsCount, lastStatus
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(String.self, forKey: .id)
		updatedAt = try? container.decodeIfPresent(Date.self, forKey: .updatedAt)
		account = try container.decode(Account.self, forKey: .account)
		if let number = try? container.decode(Int.self, forKey: .notificationsCount) {
			notificationsCount = number
		} else {
			notificationsCount = Int((try? container.decode(String.self, forKey: .notificationsCount)) ?? "") ?? 0
		}
		lastStatus = try? container.decodeIfPresent(Status.self, forKey: .lastStatus)
	}
}

/// Which notifications are held back as requests, and how many are waiting.
public struct NotificationPolicy: Codable, Hashable, Sendable {
	/// What happens to notifications from a group of people.
	public struct Handling: RawRepresentable, Codable, Hashable, Sendable {
		public var rawValue: String
		public init(rawValue: String) { self.rawValue = rawValue }

		public static let accept = Handling(rawValue: "accept")
		/// Held back as a request.
		public static let filter = Handling(rawValue: "filter")
		/// Dropped without a trace.
		public static let drop = Handling(rawValue: "drop")
	}

	public struct Summary: Codable, Hashable, Sendable {
		public var pendingRequestsCount: Int
		public var pendingNotificationsCount: Int
	}

	public var forNotFollowing: Handling
	public var forNotFollowers: Handling
	public var forNewAccounts: Handling
	public var forPrivateMentions: Handling
	public var forLimitedAccounts: Handling
	public var summary: Summary?

	public enum Group: String, CaseIterable, Sendable {
		case notFollowing = "for_not_following"
		case notFollowers = "for_not_followers"
		case newAccounts = "for_new_accounts"
		case privateMentions = "for_private_mentions"
		case limitedAccounts = "for_limited_accounts"
	}

	public subscript(group: Group) -> Handling {
		get {
			switch group {
			case .notFollowing: forNotFollowing
			case .notFollowers: forNotFollowers
			case .newAccounts: forNewAccounts
			case .privateMentions: forPrivateMentions
			case .limitedAccounts: forLimitedAccounts
			}
		}
		set {
			switch group {
			case .notFollowing: forNotFollowing = newValue
			case .notFollowers: forNotFollowers = newValue
			case .newAccounts: forNewAccounts = newValue
			case .privateMentions: forPrivateMentions = newValue
			case .limitedAccounts: forLimitedAccounts = newValue
			}
		}
	}
}

extension MastodonClient {
	public func notificationRequests() async throws -> [NotificationRequest] {
		try await get("/api/v1/notifications/requests", query: [URLQueryItem(name: "limit", value: "40")])
	}

	/// Lets their notifications through from now on.
	public func acceptRequest(id: String) async throws {
		let _: EmptyResponse = try await postForm("/api/v1/notifications/requests/\(Self.pathComponent(id))/accept", fields: [])
	}

	/// Throws away what they sent.
	public func dismissRequest(id: String) async throws {
		let _: EmptyResponse = try await postForm("/api/v1/notifications/requests/\(Self.pathComponent(id))/dismiss", fields: [])
	}

	public func notificationPolicy() async throws -> NotificationPolicy {
		try await get("/api/v2/notifications/policy")
	}

	/// Changes how one group of people is handled; answers the new policy.
	public func setNotificationPolicy(_ group: NotificationPolicy.Group, to handling: NotificationPolicy.Handling) async throws -> NotificationPolicy {
		try await postForm("/api/v2/notifications/policy", fields: [(group.rawValue, handling.rawValue)], method: .patch)
	}
}
