import Foundation
import MastodonAPI
import Observation

/// A timeline of posts, newest first: the first page, older pages as the
/// person reaches the end, and a refresh.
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
	/// A failed attempt to load older posts, shown at the end of the list.
	public private(set) var olderProblem: String?
	/// A failed refresh while posts are showing. The app announces it once,
	/// then clears it.
	public private(set) var refreshProblem: String?
	/// The clock the labels are read against, moved on at each load so
	/// "4 minutes ago" stays roughly right without rebuilding rows constantly.
	public private(set) var now: Date

	public static let emptyMessage = "No posts yet. Posts from people you follow show up here."

	private let firstPage: @Sendable () async throws -> Page<Status>
	private let pageAt: @Sendable (PageCursor<Status>) async throws -> Page<Status>
	private let clock: @Sendable () -> Date
	private var older: PageCursor<Status>?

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

	public func clearRefreshProblem() {
		refreshProblem = nil
	}

	/// What VoiceOver reads for a post.
	public func label(for status: Status, templates: PostTemplates, settings: TextSettings) -> String {
		templates.label(for: status, in: TextEnvironment(settings: settings, now: now))
	}

	/// The first load. Does nothing once something is loaded.
	public func loadIfNeeded() async {
		guard phase == .initial || isFailed else { return }
		phase = .loading
		await reload()
	}

	/// Pull to refresh: loads the newest page again.
	public func refresh() async {
		await reload()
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

	private func reload() async {
		do {
			let page = try await firstPage()
			statuses = page.items
			older = page.next
			olderProblem = nil
			refreshProblem = nil
			now = clock()
			phase = .loaded
		} catch is CancellationError {
			if statuses.isEmpty { phase = .initial }
		} catch {
			let message = Self.message(for: error, loading: "the timeline")
			// Keep what's on screen after a failed refresh; only an empty
			// timeline turns into the error state.
			if statuses.isEmpty {
				phase = .failed(message)
			} else {
				refreshProblem = message
			}
		}
	}

	static func message(for error: any Error, loading what: String) -> String {
		if let error = error as? MastodonError {
			return error.message
		}
		return "Couldn't load \(what). Try again."
	}
}
