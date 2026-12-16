import Foundation

/// The timelines of posts besides home and someone's profile.
public enum StatusTimeline: Hashable, Sendable {
	/// Posts from people on your server.
	case local
	/// Posts from everyone your server knows about.
	case federated
	/// Posts with a hashtag, without the `#`.
	case hashtag(String)
	/// One of your lists, by id.
	case list(String)
	/// Posts you bookmarked. Paged only through the Link header.
	case bookmarks
	/// Posts you favourited. Paged only through the Link header.
	case favourites

	var path: String {
		switch self {
		case .local, .federated: "/api/v1/timelines/public"
		case .hashtag(let name): "/api/v1/timelines/tag/\(MastodonClient.pathComponent(name))"
		case .list(let id): "/api/v1/timelines/list/\(MastodonClient.pathComponent(id))"
		case .bookmarks: "/api/v1/bookmarks"
		case .favourites: "/api/v1/favourites"
		}
	}

	var query: [URLQueryItem] {
		self == .local ? [URLQueryItem(name: "local", value: "true")] : []
	}

	/// Bookmarks and favourites page by ids that aren't post ids, so only
	/// the Link header can page them.
	public var pagesByPostID: Bool {
		switch self {
		case .bookmarks, .favourites: false
		default: true
		}
	}
}

/// One of the signed-in account's lists.
public struct MastodonList: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var title: String
	/// Which replies it shows; missing on older servers.
	public var repliesPolicy: RepliesPolicy?
	/// Its posts are left out of Home (Mastodon 4.2 and later).
	public var exclusive: Bool?

	public init(id: String, title: String, repliesPolicy: RepliesPolicy? = nil, exclusive: Bool? = nil) {
		self.id = id
		self.title = title
		self.repliesPolicy = repliesPolicy
		self.exclusive = exclusive
	}

	/// Which replies a list shows. Unknown values are kept.
	public struct RepliesPolicy: RawRepresentable, Codable, Hashable, Sendable {
		public var rawValue: String
		public init(rawValue: String) { self.rawValue = rawValue }

		/// Replies to anyone you follow.
		public static let followed = RepliesPolicy(rawValue: "followed")
		/// Replies to the list's members.
		public static let list = RepliesPolicy(rawValue: "list")
		public static let none = RepliesPolicy(rawValue: "none")
	}
}
