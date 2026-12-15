import Foundation

/// Something that happened to the signed-in account: a mention, a boost, a new
/// follower, and so on. Named to stay clear of Foundation's `Notification`.
public struct MastodonNotification: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var type: Kind
	public var createdAt: Date
	/// Who did it.
	public var account: Account
	/// The post involved, for mentions, boosts, favourites, polls, edits and quotes.
	public var status: Status?
	/// Notifications with the same key belong together (Mastodon 4.3 and later).
	public var groupKey: String?

	/// Unknown kinds from newer servers are kept as is, so they can still be
	/// shown with a generic description instead of failing to decode.
	public struct Kind: RawRepresentable, Codable, Hashable, Sendable {
		public var rawValue: String

		public init(rawValue: String) {
			self.rawValue = rawValue
		}

		public static let mention = Kind(rawValue: "mention")
		/// Someone you turned on notifications for posted.
		public static let status = Kind(rawValue: "status")
		public static let reblog = Kind(rawValue: "reblog")
		public static let follow = Kind(rawValue: "follow")
		public static let followRequest = Kind(rawValue: "follow_request")
		public static let favourite = Kind(rawValue: "favourite")
		/// A poll you voted in or created has ended.
		public static let poll = Kind(rawValue: "poll")
		/// A post you interacted with was edited.
		public static let update = Kind(rawValue: "update")
		/// Someone quoted your post.
		public static let quote = Kind(rawValue: "quote")
		/// A post that quoted yours was edited.
		public static let quotedUpdate = Kind(rawValue: "quoted_update")
		public static let adminSignUp = Kind(rawValue: "admin.sign_up")
		public static let adminReport = Kind(rawValue: "admin.report")
		public static let severedRelationships = Kind(rawValue: "severed_relationships")
		public static let moderationWarning = Kind(rawValue: "moderation_warning")
	}
}
