import Foundation
import MastodonAPI

/// Something a timeline lists: a post, a notification. Items compare, so
/// a text rendered for one is kept until the item changes.
public protocol TimelineItem: Identifiable, Hashable, Sendable where ID == String {
	/// Whether it is, or shows, the post with this id: what a deleted post
	/// takes away with it.
	func shows(post id: String) -> Bool
	/// Your filters that matched it.
	var filterResults: [FilterResult] { get }
	/// The post your own filters look at, if it has one.
	var filteredStatus: Status? { get }
}

extension TimelineItem {
	public func shows(post id: String) -> Bool { false }
}

extension Status: TimelineItem {
	public func shows(post id: String) -> Bool {
		self.id == id || reblog?.value.id == id
	}

	public var filteredStatus: Status? { self }
}

extension MastodonNotification: TimelineItem {
	public var filteredStatus: Status? { status }
}

extension Conversation: TimelineItem {
	public var filteredStatus: Status? { lastStatus }
}

/// What a live event does to a timeline.
public enum LiveChange<Item: TimelineItem>: Sendable {
	/// A new item, for the top.
	case insert(Item)
	/// Changed if listed, otherwise new.
	case upsert(Item)
	/// Changed, where listed.
	case replace(Item)
	/// The post with this id is gone.
	case removePost(String)
}

/// Which stream keeps a timeline live, and what its events mean there.
public struct LiveRoute<Item: TimelineItem>: Sendable {
	public var stream: StreamName
	public var change: @Sendable (StreamEvent) -> LiveChange<Item>?

	public init(stream: StreamName, change: @escaping @Sendable (StreamEvent) -> LiveChange<Item>?) {
		self.stream = stream
		self.change = change
	}

	/// New, edited and deleted posts.
	public static func posts(on stream: StreamName) -> LiveRoute<Status> {
		LiveRoute<Status>(stream: stream) { event in
			switch event {
			case .update(let status): .insert(status)
			case .statusUpdate(let status): .replace(status)
			case .delete(let id): .removePost(id)
			case .notification, .conversation: nil
			}
		}
	}

	/// New notifications, of the given kinds or all.
	public static func notifications(_ kinds: Set<MastodonNotification.Kind>? = nil) -> LiveRoute<MastodonNotification> {
		LiveRoute<MastodonNotification>(stream: .user) { event in
			guard case .notification(let notification) = event,
				kinds?.contains(notification.type) ?? true
			else { return nil }
			return .insert(notification)
		}
	}
}

/// How a timeline speaks of what it lists.
public struct TimelineWords: Sendable, Equatable {
	/// "post"
	public var singular: String
	/// "posts"
	public var plural: String
	/// "the timeline", for "Couldn't load the timeline."
	public var whole: String
	/// What an empty list says.
	public var emptyMessage: String

	public init(singular: String, plural: String, whole: String, emptyMessage: String) {
		self.singular = singular
		self.plural = plural
		self.whole = whole
		self.emptyMessage = emptyMessage
	}

	public static let posts = TimelineWords(singular: "post", plural: "posts", whole: "the timeline", emptyMessage: "Posts from people you follow show up here.")
	public static let mentions = TimelineWords(singular: "mention", plural: "mentions", whole: "mentions", emptyMessage: "Posts that mention you show up here.")
	public static let bookmarks = TimelineWords(singular: "post", plural: "posts", whole: "bookmarks", emptyMessage: "Posts you bookmark show up here.")
	public static let favourites = TimelineWords(singular: "post", plural: "posts", whole: "favourites", emptyMessage: "Posts you favourite show up here.")
	public static let local = TimelineWords(singular: "post", plural: "posts", whole: "the local timeline", emptyMessage: "Posts from people on your server show up here.")
	public static let federated = TimelineWords(singular: "post", plural: "posts", whole: "the federated timeline", emptyMessage: "Posts from across the network show up here.")
	public static let hashtag = TimelineWords(singular: "post", plural: "posts", whole: "the hashtag", emptyMessage: "No one your server knows has used this hashtag yet.")
	public static let list = TimelineWords(singular: "post", plural: "posts", whole: "the list", emptyMessage: "Posts from the people on this list show up here.")
	public static let directMessages = TimelineWords(singular: "conversation", plural: "conversations", whole: "direct messages", emptyMessage: "Posts only you and the people you mention can see show up here.")
	public static let notifications = TimelineWords(singular: "notification", plural: "notifications", whole: "notifications", emptyMessage: "Mentions, boosts, favourites and new followers show up here.")
}

public typealias TimelineRequest = FeedRequest<Status>
public typealias TimelineSource = TimelineFeed<Status>

/// Which part of a timeline to load.
public enum FeedRequest<Item: TimelineItem>: Sendable, Hashable {
	case newest
	/// Posts older than this one.
	case olderThan(String)
	/// The posts right after this one (the oldest of the newer ones).
	case newerThan(String)
	/// The next page from a Link header.
	case page(PageCursor<Item>)
}

/// Where a timeline's items come from, and where its reading position is kept.
public struct TimelineFeed<Item: TimelineItem>: Sendable {
	public var load: @Sendable (FeedRequest<Item>) async throws -> Page<Item>
	/// One item by id, for opening at the reading position.
	public var item: @Sendable (String) async throws -> Item
	public var words: TimelineWords
	/// Where its live updates come from; nil when it has none.
	public var live: LiveRoute<Item>?
	/// The saved reading position, if the timeline has one.
	public var readPosition: (@Sendable () async throws -> String?)?
	public var saveReadPosition: (@Sendable (String) async throws -> Void)?
	/// Which of your filters apply to it; nil for none (bookmarks,
	/// favourites).
	public var filterContext: FilterContext?

	public init(
		load: @escaping @Sendable (FeedRequest<Item>) async throws -> Page<Item>,
		item: @escaping @Sendable (String) async throws -> Item,
		words: TimelineWords,
		live: LiveRoute<Item>? = nil,
		readPosition: (@Sendable () async throws -> String?)? = nil,
		saveReadPosition: (@Sendable (String) async throws -> Void)? = nil
	) {
		self.load = load
		self.item = item
		self.words = words
		self.live = live
		self.readPosition = readPosition
		self.saveReadPosition = saveReadPosition
	}

	/// Where reading stopped, kept in the server's markers so other apps share
	/// it, or nothing when it isn't synced.
	static func marker(_ timeline: MarkerTimeline, in client: MastodonClient, sync: Bool) -> (read: (@Sendable () async throws -> String?)?, save: (@Sendable (String) async throws -> Void)?) {
		guard sync else { return (nil, nil) }
		return (
			{ try await client.markers([timeline])[timeline.rawValue]?.lastReadID },
			{ id in _ = try await client.saveMarker(timeline, lastReadID: id) }
		)
	}
}

extension TimelineFeed where Item == Status {
	public init(
		load: @escaping @Sendable (FeedRequest<Status>) async throws -> Page<Status>,
		status: @escaping @Sendable (String) async throws -> Status,
		live: LiveRoute<Status>? = nil,
		readPosition: (@Sendable () async throws -> String?)? = nil,
		saveReadPosition: (@Sendable (String) async throws -> Void)? = nil
	) {
		self.init(load: load, item: status, words: .posts, live: live, readPosition: readPosition, saveReadPosition: saveReadPosition)
	}

	/// The home timeline, with its reading position synced through the
	/// server's markers so other apps share it.
	public static func home(_ client: MastodonClient, syncReadPosition: Bool = true) -> TimelineSource {
		let marker = marker(.home, in: client, sync: syncReadPosition)
		var feed = TimelineSource(
			load: { request in
				switch request {
				case .newest: try await client.homeTimeline(limit: 40)
				case .olderThan(let id): try await client.homeTimeline(limit: 40, maxID: id)
				case .newerThan(let id): try await client.homeTimeline(limit: 40, minID: id)
				case .page(let cursor): try await client.page(cursor)
				}
			},
			status: { try await client.status(id: $0) },
			live: .posts(on: .user),
			readPosition: marker.read,
			saveReadPosition: marker.save
		)
		feed.filterContext = .home
		return feed
	}
}

extension TimelineFeed where Item == Status {
	/// Local, federated, a hashtag, a list, bookmarks or favourites. None of
	/// them has a reading position: they open at the newest.
	public static func statuses(_ timeline: StatusTimeline, client: MastodonClient) -> TimelineFeed {
		var feed = TimelineFeed(
			load: { request in
				switch request {
				case .newest:
					return try await client.statuses(from: timeline, limit: 40)
				case .olderThan(let id) where timeline.pagesByPostID:
					return try await client.statuses(from: timeline, limit: 40, maxID: id)
				case .newerThan(let id) where timeline.pagesByPostID:
					return try await client.statuses(from: timeline, limit: 40, minID: id)
				case .olderThan, .newerThan:
					// Can't page from a post here: the newest page, whose new
					// posts the timeline puts on top.
					return try await client.statuses(from: timeline, limit: 40)
				case .page(let cursor):
					return try await client.page(cursor)
				}
			},
			item: { try await client.status(id: $0) },
			words: words(timeline),
			live: stream(timeline).map { LiveRoute<Status>.posts(on: $0) }
		)
		feed.filterContext = filterContext(timeline)
		return feed
	}

	/// Lists count as home, as on the web.
	static func filterContext(_ timeline: StatusTimeline) -> FilterContext? {
		switch timeline {
		case .local, .federated, .hashtag: .public
		case .list: .home
		case .bookmarks, .favourites: nil
		}
	}

	static func stream(_ timeline: StatusTimeline) -> StreamName? {
		switch timeline {
		case .local: .local
		case .federated: .federated
		case .hashtag(let name): .hashtag(name)
		case .list(let id): .list(id)
		case .bookmarks, .favourites: nil
		}
	}

	static func words(_ timeline: StatusTimeline) -> TimelineWords {
		switch timeline {
		case .local: .local
		case .federated: .federated
		case .hashtag: .hashtag
		case .list: .list
		case .bookmarks: .bookmarks
		case .favourites: .favourites
		}
	}
}

extension TimelineFeed where Item == MastodonNotification {
	/// Notifications that mention you, as their own timeline. No reading
	/// position: the notifications marker belongs to all of them.
	public static func mentions(_ client: MastodonClient) -> TimelineFeed {
		var feed = TimelineFeed(
			load: { request in
				switch request {
				case .newest: try await client.notifications(limit: 40, types: [.mention])
				case .olderThan(let id): try await client.notifications(limit: 40, maxID: id, types: [.mention])
				case .newerThan(let id): try await client.notifications(limit: 40, minID: id, types: [.mention])
				case .page(let cursor): try await client.page(cursor)
				}
			},
			item: { try await client.notification(id: $0) },
			words: .mentions,
			live: .notifications([.mention])
		)
		feed.filterContext = .notifications
		return feed
	}

	/// All notifications, opening where the person stopped reading them
	/// (shared with other apps through the server's markers).
	public static func notifications(_ client: MastodonClient, syncReadPosition: Bool = true) -> TimelineFeed {
		let marker = marker(.notifications, in: client, sync: syncReadPosition)
		var feed = TimelineFeed(
			load: { request in
				switch request {
				case .newest: try await client.notifications(limit: 40)
				case .olderThan(let id): try await client.notifications(limit: 40, maxID: id)
				case .newerThan(let id): try await client.notifications(limit: 40, minID: id)
				case .page(let cursor): try await client.page(cursor)
				}
			},
			item: { try await client.notification(id: $0) },
			words: .notifications,
			live: .notifications(),
			readPosition: marker.read,
			saveReadPosition: marker.save
		)
		feed.filterContext = .notifications
		return feed
	}
}

extension TimelineFeed where Item == Conversation {
	/// Private conversations. The server pages them only through its Link
	/// header, so a refresh starts at the newest page, whose new
	/// conversations go on top.
	public static func directMessages(_ client: MastodonClient) -> TimelineFeed {
		var feed = TimelineFeed(
			load: { request in
				switch request {
				case .newest, .olderThan, .newerThan: try await client.conversations(limit: 40)
				case .page(let cursor): try await client.page(cursor)
				}
			},
			item: { id in
				// No endpoint for one; only asked for with a reading position,
				// which direct messages don't keep.
				guard let found = try await client.conversations(limit: 40).items.first(where: { $0.id == id }) else {
					throw MastodonError.notFound
				}
				return found
			},
			words: .directMessages,
			live: LiveRoute(stream: .direct) { event in
				guard case .conversation(let conversation) = event else { return nil }
				return .upsert(conversation)
			}
		)
		feed.filterContext = .thread
		return feed
	}
}
