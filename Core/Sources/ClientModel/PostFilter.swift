import Foundation
import MastodonAPI

/// Which of someone's posts their profile lists. The server filters replies,
/// boosts and posts with media; posts without media are picked out here.
public struct PostFilter: Sendable, Hashable {
	public enum Media: Sendable, Hashable {
		case any
		/// Only posts with pictures, video or audio.
		case with
		/// Only posts without any.
		case without
	}

	/// Their replies to others too.
	public var replies: Bool
	/// Posts they boosted too.
	public var boosts: Bool
	public var media: Media

	/// As on their profile page: posts and boosts, no replies.
	public init(replies: Bool = false, boosts: Bool = true, media: Media = .any) {
		self.replies = replies
		self.boosts = boosts
		self.media = media
	}

	public var isDefault: Bool { self == PostFilter() }

	/// Whether a post the server sent belongs in the list.
	public func includes(_ status: Status) -> Bool {
		switch media {
		case .without: status.displayed.mediaAttachments.isEmpty
		case .any, .with: true
		}
	}

	/// What an empty list says.
	public var emptyMessage: String {
		isDefault ? "No posts yet." : "No posts match these filters."
	}
}

extension TimelineFeed where Item == Status {
	/// Someone's posts, as the filter picks them. When the filter leaves a
	/// whole page empty, the next pages are read too (a few at most), so the
	/// list doesn't look finished while older posts would match.
	public static func account(_ client: MastodonClient, id: String, filter: PostFilter = PostFilter()) -> TimelineSource {
		@Sendable func fetch(maxID: String? = nil, minID: String? = nil) async throws -> Page<Status> {
			try await client.accountStatuses(
				id: id,
				limit: 40,
				maxID: maxID,
				minID: minID,
				excludeReplies: !filter.replies,
				excludeReblogs: !filter.boosts,
				onlyMedia: filter.media == .with
			)
		}
		var feed = TimelineSource(
			load: { request in
				switch request {
				case .newest: try await TimelineSource.filtered(try await fetch(), by: filter, client: client)
				case .olderThan(let older): try await TimelineSource.filtered(try await fetch(maxID: older), by: filter, client: client)
				case .newerThan(let newer): try await TimelineSource.filtered(try await fetch(minID: newer), by: filter, client: client, readAhead: false)
				case .page(let cursor): try await TimelineSource.filtered(try await client.page(cursor), by: filter, client: client)
				}
			},
			item: { try await client.status(id: $0) },
			words: TimelineWords(singular: "post", plural: "posts", whole: "their posts", emptyMessage: filter.emptyMessage)
		)
		feed.filterContext = .account
		return feed
	}

	/// The page without what the filter leaves out, reading on while that
	/// leaves nothing and there's more.
	static func filtered(_ first: Page<Status>, by filter: PostFilter, client: MastodonClient, readAhead: Bool = true, maxPages: Int = 5) async throws -> Page<Status> {
		var page = first
		var items = page.items.filter(filter.includes)
		var read = 1
		while readAhead, items.isEmpty, read < maxPages, let next = page.next {
			page = try await client.page(next)
			items = page.items.filter(filter.includes)
			read += 1
		}
		return Page(items: items, next: page.next, previous: first.previous, unreadableCount: page.unreadableCount)
	}
}
