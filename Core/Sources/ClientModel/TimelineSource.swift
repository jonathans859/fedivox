import Foundation
import MastodonAPI

/// Something a timeline lists: a post, a notification.
public protocol TimelineItem: Identifiable, Sendable where ID == String {}

extension Status: TimelineItem {}
extension MastodonNotification: TimelineItem {}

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
	/// The saved reading position, if the timeline has one.
	public var readPosition: (@Sendable () async throws -> String?)?
	public var saveReadPosition: (@Sendable (String) async throws -> Void)?

	public init(
		load: @escaping @Sendable (FeedRequest<Item>) async throws -> Page<Item>,
		item: @escaping @Sendable (String) async throws -> Item,
		words: TimelineWords,
		readPosition: (@Sendable () async throws -> String?)? = nil,
		saveReadPosition: (@Sendable (String) async throws -> Void)? = nil
	) {
		self.load = load
		self.item = item
		self.words = words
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
		readPosition: (@Sendable () async throws -> String?)? = nil,
		saveReadPosition: (@Sendable (String) async throws -> Void)? = nil
	) {
		self.init(load: load, item: status, words: .posts, readPosition: readPosition, saveReadPosition: saveReadPosition)
	}

	/// The home timeline, with its reading position synced through the
	/// server's markers so other apps share it.
	public static func home(_ client: MastodonClient, syncReadPosition: Bool = true) -> TimelineSource {
		let marker = marker(.home, in: client, sync: syncReadPosition)
		return TimelineSource(
			load: { request in
				switch request {
				case .newest: try await client.homeTimeline(limit: 40)
				case .olderThan(let id): try await client.homeTimeline(limit: 40, maxID: id)
				case .newerThan(let id): try await client.homeTimeline(limit: 40, minID: id)
				case .page(let cursor): try await client.page(cursor)
				}
			},
			status: { try await client.status(id: $0) },
			readPosition: marker.read,
			saveReadPosition: marker.save
		)
	}

	/// Someone's posts and boosts, as on their profile. No reading position.
	public static func account(_ client: MastodonClient, id: String) -> TimelineSource {
		TimelineSource(
			load: { request in
				switch request {
				case .newest: try await client.accountStatuses(id: id, limit: 40)
				case .olderThan(let older): try await client.accountStatuses(id: id, limit: 40, maxID: older)
				case .newerThan(let newer): try await client.accountStatuses(id: id, limit: 40, minID: newer)
				case .page(let cursor): try await client.page(cursor)
				}
			},
			status: { try await client.status(id: $0) }
		)
	}
}

extension TimelineFeed where Item == MastodonNotification {
	/// All notifications, opening where the person stopped reading them
	/// (shared with other apps through the server's markers).
	public static func notifications(_ client: MastodonClient, syncReadPosition: Bool = true) -> TimelineFeed {
		let marker = marker(.notifications, in: client, sync: syncReadPosition)
		return TimelineFeed(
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
			readPosition: marker.read,
			saveReadPosition: marker.save
		)
	}
}
