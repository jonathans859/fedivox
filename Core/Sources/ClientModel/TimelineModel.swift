import Foundation
import MastodonAPI
import Observation

/// A timeline of posts, newest first: the first page, older pages as the
/// person reaches the end, and refreshes that add newer posts above without
/// replacing what's there, so the reading position can stay put.
@MainActor
@Observable
public final class TimelineModel {
	public enum Phase: Equatable, Sendable {
		/// Nothing loaded yet.
		case initial
		case loading
		case loaded
		/// The first page failed; the message is a sentence.
		case failed(String)
	}

	public private(set) var statuses: [Status] = []
	public private(set) var phase = Phase.initial
	public private(set) var isLoadingOlder = false
	public private(set) var isRefreshing = false
	/// A failed attempt to load older posts, shown at the end of the list.
	public private(set) var olderProblem: String?
	/// A short sentence for VoiceOver after a refresh ("3 new posts.", or why
	/// it failed). The app announces it once, then clears it.
	public private(set) var announcement: String?
	/// The clock the labels are read against, moved on at each load so
	/// "4 minutes ago" stays roughly right without rebuilding rows constantly.
	public private(set) var now: Date
	/// When the timeline was last brought up to date.
	public private(set) var lastUpdated: Date?

	public static let emptyMessage = "No posts yet. Posts from people you follow show up here."
	/// More missing posts than this many pages, and a refresh starts over
	/// instead of filling the gap page by page.
	static let maxNewerPages = 10

	private let firstPage: @Sendable () async throws -> Page<Status>
	private let pageAt: @Sendable (PageCursor<Status>) async throws -> Page<Status>
	private let clock: @Sendable () -> Date
	private var older: PageCursor<Status>?
	/// Posts newer than the newest shown (`min_id`), from the Link header.
	private var newer: PageCursor<Status>?

	public init(
		firstPage: @escaping @Sendable () async throws -> Page<Status>,
		pageAt: @escaping @Sendable (PageCursor<Status>) async throws -> Page<Status>,
		clock: @escaping @Sendable () -> Date = { Date() }
	) {
		self.firstPage = firstPage
		self.pageAt = pageAt
		self.clock = clock
		self.now = clock()
	}

	/// The home timeline of a signed-in account.
	public convenience init(home client: MastodonClient) {
		self.init(
			firstPage: { try await client.homeTimeline(limit: 40) },
			pageAt: { try await client.page($0) }
		)
	}

	public var hasOlder: Bool { older != nil }

	public func clearAnnouncement() {
		announcement = nil
	}

	/// True when the timeline hasn't been updated for `interval` seconds, for
	/// refreshing when the app comes back.
	public func isStale(after interval: TimeInterval) -> Bool {
		guard let lastUpdated else { return false }
		return clock().timeIntervalSince(lastUpdated) >= interval
	}

	/// What VoiceOver reads for a post.
	public func label(for status: Status, templates: PostTemplates, settings: TextSettings) -> String {
		templates.label(for: status, in: TextEnvironment(settings: settings, now: now))
	}

	/// The first load. Does nothing once something is loaded.
	public func loadIfNeeded() async {
		guard phase == .initial || isFailed else { return }
		phase = .loading
		do {
			try await replaceWithFirstPage()
		} catch is CancellationError {
			phase = .initial
		} catch {
			phase = .failed(Self.message(for: error, loading: "the timeline"))
		}
	}

	/// Adds the posts that are newer than the newest one shown, above it.
	/// Returns how many were added, so the app can keep the reading position.
	/// A `quiet` refresh (one the person didn't ask for, like coming back to
	/// the app) only speaks up when there are new posts.
	@discardableResult
	public func refresh(quiet: Bool = false) async -> Int {
		guard phase == .loaded, !isRefreshing else {
			if phase != .loaded { await loadIfNeeded() }
			return 0
		}
		isRefreshing = true
		defer { isRefreshing = false }
		do {
			let added = try await addNewer()
			now = clock()
			lastUpdated = now
			if added > 0 {
				announcement = "\(SpokenText.count(added, "new post")) above."
			} else if !quiet {
				announcement = "No new posts."
			}
			return added
		} catch is CancellationError {
			return 0
		} catch {
			// The posts stay; say why nothing changed, if they asked.
			if !quiet {
				announcement = Self.message(for: error, loading: "new posts")
			}
			return 0
		}
	}

	/// Loads the next older page, when there is one.
	public func loadOlder() async {
		guard let cursor = older, !isLoadingOlder, phase == .loaded else { return }
		isLoadingOlder = true
		olderProblem = nil
		defer { isLoadingOlder = false }
		do {
			let page = try await pageAt(cursor)
			let known = Set(statuses.map(\.id))
			statuses.append(contentsOf: page.items.filter { !known.contains($0.id) })
			older = page.next
			now = clock()
		} catch is CancellationError {
		} catch {
			olderProblem = Self.message(for: error, loading: "older posts")
		}
	}

	private var isFailed: Bool {
		if case .failed = phase { return true }
		return false
	}

	private func replaceWithFirstPage() async throws {
		let page = try await firstPage()
		statuses = page.items
		older = page.next
		newer = page.previous
		olderProblem = nil
		now = clock()
		lastUpdated = now
		phase = .loaded
	}

	/// Follows `min_id` pages until there's nothing newer. Each page holds the
	/// posts right after the newest one shown, newest first.
	private func addNewer() async throws -> Int {
		guard var cursor = newer else {
			let before = Set(statuses.map(\.id))
			try await replaceWithFirstPage()
			return statuses.count { !before.contains($0.id) }
		}
		var added = 0
		for _ in 0..<Self.maxNewerPages {
			let page = try await pageAt(cursor)
			let known = Set(statuses.map(\.id))
			let fresh = page.items.filter { !known.contains($0.id) }
			guard !fresh.isEmpty else { return added }
			statuses.insert(contentsOf: fresh, at: 0)
			added += fresh.count
			// An empty page carries no Link header, so only move on when the
			// server gave a new cursor.
			guard let next = page.previous else { return added }
			cursor = next
			newer = next
		}
		// Too far behind to fill page by page: start from the newest page.
		let before = Set(statuses.map(\.id))
		try await replaceWithFirstPage()
		return statuses.count { !before.contains($0.id) }
	}

	static func message(for error: any Error, loading what: String) -> String {
		if let error = error as? MastodonError {
			return error.message
		}
		return "Couldn't load \(what). Try again."
	}
}
