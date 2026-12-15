import Foundation

/// A user profile. `note` and field values are HTML.
public struct Account: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	/// The name without the server, for example `alice`.
	public var username: String
	/// `alice` for accounts on your own server, `alice@example.social` for others.
	public var acct: String
	/// May be empty: then show `username` instead.
	public var displayName: String
	public var locked: Bool
	public var bot: Bool
	public var group: Bool?
	public var discoverable: Bool?
	public var createdAt: Date
	public var note: String
	@LenientURL public var url: URL?
	@LenientURL public var avatar: URL?
	@LenientURL public var avatarStatic: URL?
	/// Alt text for the avatar, newer servers only. Often empty.
	public var avatarDescription: String?
	@LenientURL public var header: URL?
	@LenientURL public var headerStatic: URL?
	public var followersCount: Int
	public var followingCount: Int
	public var statusesCount: Int
	/// The day of the last post, without a time.
	public var lastStatusAt: Date?
	public var emojis: [CustomEmoji]
	public var fields: [Field]
	/// Set when the account has moved to another one.
	public var moved: Indirect<Account>?

	/// The profile's extra name and value pairs.
	public struct Field: Codable, Hashable, Sendable {
		public var name: String
		/// HTML.
		public var value: String
		/// When the server last confirmed the link in `value` points back here.
		public var verifiedAt: Date?
	}
}
