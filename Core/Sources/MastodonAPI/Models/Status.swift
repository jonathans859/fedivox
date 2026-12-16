import Foundation

/// A post. A boost is a status of its own whose `reblog` holds the boosted post.
public struct Status: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var uri: String
	@LenientURL public var url: URL?
	public var createdAt: Date
	public var editedAt: Date?
	public var account: Account
	/// HTML. Empty for a boost, whose text is in `reblog`.
	public var content: String
	public var visibility: Visibility
	public var sensitive: Bool
	/// The content warning. Empty when there is none.
	public var spoilerText: String
	public var mediaAttachments: [MediaAttachment]
	public var mentions: [Mention]
	public var tags: [Tag]
	public var emojis: [CustomEmoji]
	public var reblogsCount: Int
	public var favouritesCount: Int
	public var repliesCount: Int
	/// Missing before Mastodon 4.5 and on other server software.
	public var quotesCount: Int?
	public var inReplyToID: String?
	public var inReplyToAccountID: String?
	public var language: String?
	public var reblog: Indirect<Status>?
	public var quote: Quote?
	/// Who may quote it, and whether you may. Missing before Mastodon 4.5.
	public var quoteApproval: QuoteApproval?
	public var poll: Poll?
	public var card: PreviewCard?

	// Only present when the request was made with a login.
	public var favourited: Bool?
	public var reblogged: Bool?
	public var bookmarked: Bool?
	public var muted: Bool?
	public var pinned: Bool?
	/// Your filters that matched it. The server sends matches for every
	/// context; which apply depends on where the post is shown.
	public var filtered: [FilterResult]?

	enum CodingKeys: String, CodingKey {
		case id, uri, url, createdAt, editedAt, account, content, visibility, sensitive
		case spoilerText, mediaAttachments, mentions, tags, emojis
		case reblogsCount, favouritesCount, repliesCount, quotesCount
		case inReplyToID = "inReplyToId"
		case inReplyToAccountID = "inReplyToAccountId"
		case language, reblog, quote, quoteApproval, poll, card
		case favourited, reblogged, bookmarked, muted, pinned, filtered
	}

	/// The post whose text and media to show: the boosted post for a boost,
	/// otherwise this one.
	public var displayed: Status {
		reblog?.value ?? self
	}
}

/// Who can see a post. Unknown values from other server software are kept as is.
public struct Visibility: RawRepresentable, Codable, Hashable, Sendable {
	public var rawValue: String

	public init(rawValue: String) {
		self.rawValue = rawValue
	}

	public static let `public` = Visibility(rawValue: "public")
	/// Public, but kept out of public timelines and search.
	public static let unlisted = Visibility(rawValue: "unlisted")
	/// Followers only.
	public static let `private` = Visibility(rawValue: "private")
	/// Mentioned people only.
	public static let direct = Visibility(rawValue: "direct")
}

/// A quote of another post (Mastodon 4.5 and later).
///
/// The quoted post is either embedded (`quotedStatus`), or, for a quote inside a
/// quoted post, only referenced by id (`quotedStatusID`). It's missing when the
/// state isn't `accepted`.
public struct Quote: Codable, Hashable, Sendable {
	public var state: State
	public var quotedStatus: Indirect<Status>?
	public var quotedStatusID: String?

	enum CodingKeys: String, CodingKey {
		case state, quotedStatus
		case quotedStatusID = "quotedStatusId"
	}

	public struct State: RawRepresentable, Codable, Hashable, Sendable {
		public var rawValue: String

		public init(rawValue: String) {
			self.rawValue = rawValue
		}

		public static let pending = State(rawValue: "pending")
		public static let accepted = State(rawValue: "accepted")
		public static let rejected = State(rawValue: "rejected")
		public static let revoked = State(rawValue: "revoked")
		public static let deleted = State(rawValue: "deleted")
		public static let unauthorized = State(rawValue: "unauthorized")
	}
}

/// Who may quote a post (Mastodon 4.5 and later).
public struct QuoteApproval: Codable, Hashable, Sendable {
	/// For you: `automatic` (quoting just works), `manual` (the author
	/// approves first), `denied` or `unknown`.
	public var currentUser: String?

	public init(currentUser: String?) {
		self.currentUser = currentUser
	}

	enum CodingKeys: String, CodingKey {
		case currentUser
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		currentUser = try? container.decodeIfPresent(String.self, forKey: .currentUser)
	}
}

public struct Mention: Codable, Hashable, Sendable, Identifiable {
	/// The mentioned account's id.
	public var id: String
	public var username: String
	public var acct: String
	@LenientURL public var url: URL?
}

public struct Tag: Codable, Hashable, Sendable {
	/// Without the leading `#`.
	public var name: String
	@LenientURL public var url: URL?

	public init(name: String, url: URL?) {
		self.name = name
		self.url = url
	}
}

/// A `:shortcode:` the server replaces with an image.
public struct CustomEmoji: Codable, Hashable, Sendable {
	public var shortcode: String
	@LenientURL public var url: URL?
	@LenientURL public var staticURL: URL?
	public var visibleInPicker: Bool?
	public var category: String?

	enum CodingKeys: String, CodingKey {
		case shortcode, url
		case staticURL = "staticUrl"
		case visibleInPicker, category
	}
}
