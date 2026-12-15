import Foundation
import MastodonAPI

/// Which part of a timeline to load.
public enum TimelineRequest: Sendable, Hashable {
	case newest
	/// Posts older than this one.
	case olderThan(String)
	/// The posts right after this one (the oldest of the newer ones).
	case newerThan(String)
	/// The next page from a Link header.
	case page(PageCursor<Status>)
}

/// Where a timeline's posts come from, and where its reading position is kept.
public struct TimelineSource: Sendable {
	public var load: @Sendable (TimelineRequest) async throws -> Page<Status>
	public var status: @Sendable (String) async throws -> Status
	/// The saved reading position, if the timeline has one.
	public var readPosition: (@Sendable () async throws -> String?)?
	public var saveReadPosition: (@Sendable (String) async throws -> Void)?

	public init(
		load: @escaping @Sendable (TimelineRequest) async throws -> Page<Status>,
		status: @escaping @Sendable (String) async throws -> Status,
		readPosition: (@Sendable () async throws -> String?)? = nil,
		saveReadPosition: (@Sendable (String) async throws -> Void)? = nil
	) {
		self.load = load
		self.status = status
		self.readPosition = readPosition
		self.saveReadPosition = saveReadPosition
	}

	/// The home timeline, with its reading position synced through the
	/// server's markers so other apps share it.
	public static func home(_ client: MastodonClient, syncReadPosition: Bool = true) -> TimelineSource {
		var readPosition: (@Sendable () async throws -> String?)?
		var saveReadPosition: (@Sendable (String) async throws -> Void)?
		if syncReadPosition {
			readPosition = { try await client.markers([.home])["home"]?.lastReadID }
			saveReadPosition = { id in
				_ = try await client.saveMarker(.home, lastReadID: id)
			}
		}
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
			readPosition: readPosition,
			saveReadPosition: saveReadPosition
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
