import Foundation
import MastodonAPI
import Observation

public typealias TimelineModel = Timeline<Status>
public typealias NotificationTimeline = Timeline<MastodonNotification>
public typealias ConversationTimeline = Timeline<Conversation>

/// A timeline of posts or notifications, newest first: it opens at the saved
/// reading position (or the newest), loads older pages as the person reaches
/// the end, and refreshes by adding newer items above without replacing
/// anything, so the reading position stays put.
@MainActor
@Observable
public final class Timeline<Item: TimelineItem> {
	public enum Phase: Equatable, Sendable {
		/// Nothing loaded yet.
		case initial
		case loading
		case loaded
		/// The first page failed; the message is a sentence.
		case failed(String)
	}

	public private(set) var items: [Item] = []
	public private(set) var phase = Phase.initial
	public private(set) var isLoadingOlder = false
	public private(set) var isRefreshing = false
	/// A failed attempt to load older posts, shown at the end of the list.
	public private(set) var olderProblem: String?
	/// A short sentence for VoiceOver after a refresh ("3 new posts above.",
	/// or why it failed). The app announces it once, then clears it.
	public private(set) var announcement: String?
	/// True after opening at the saved reading position, until the unread
	/// posts above it are loaded. The app calls `loadUnreadAbove()` once the
	/// list is on screen and VoiceOver has settled on the first row, which is
	/// the saved post.
	public private(set) var hasUnreadAbovePending = false
	/// The clock the labels are read against, moved on at each load so
	/// "4 minutes ago" stays roughly right without rebuilding rows constantly.
	public private(set) var now: Date
	/// When the timeline was last brought up to date.
	public private(set) var lastUpdated: Date?
	/// Goes up each time the reading position is saved, so anything counting
	/// unread items can count again.
	public private(set) var savedPositions = 0

	/// More missing posts than this many pages, and a refresh starts over from
	/// the newest page instead of filling the gap page by page.
	static var maxNewerPages: Int { 10 }

	private let source: TimelineFeed<Item>
	private let clock: @Sendable () -> Date
	/// How long the reading position has to stay put before it's saved.
	private let saveDelay: Duration
	private var older: PageCursor<Item>?
	/// Items newer than the newest shown, from the Link header.
	private var newer: PageCursor<Item>?
	private var lastSavedPosition: String?
	private var pendingPosition: String?
	private var saveTask: Task<Void, Never>?

	public init(source: TimelineFeed<Item>, saveDelay: Duration = .seconds(3), clock: @escaping @Sendable () -> Date = { Date() }) {
		self.source = source
		self.saveDelay = saveDelay
		self.clock = clock
		self.now = clock()
	}

	public var hasOlder: Bool { older != nil }

	/// Swaps in a changed copy of an item, by id; nothing if it's gone.
	public func replace(_ item: Item) {
		if let index = items.firstIndex(where: { $0.id == item.id }) {
			items[index] = item
		}
	}

	/// How this timeline speaks of what it lists.
	public var words: TimelineWords { source.words }

	/// What an empty timeline says.
	public var emptyMessage: String { source.words.emptyMessage }

	public func clearAnnouncement() {
		announcement = nil
	}

	/// True when the timeline hasn't been updated for `interval` seconds, for
	/// refreshing when the app comes back.
	public func isStale(after interval: TimeInterval) -> Bool {
		guard let lastUpdated else { return false }
		return clock().timeIntervalSince(lastUpdated) >= interval
	}

	// MARK: Loading

	/// The first load: the saved reading position as the first row with the
	/// older posts below it (the unread posts above come with
	/// `loadUnreadAbove()`), or the newest posts when there's no position.
	/// Does nothing once something is loaded.
	public func loadIfNeeded() async {
		guard phase == .initial || isFailed else { return }
		phase = .loading
		do {
			if let position = await savedPosition(), try await load(at: position) {
				lastSavedPosition = position
				hasUnreadAbovePending = true
			} else {
				try await replaceWithNewest()
			}
		} catch is CancellationError {
			phase = .initial
		} catch {
			phase = .failed(Self.message(for: error, loading: source.words.whole))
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
			let added = try await addNewer(startingOverWhenFarBehind: true)
			now = clock()
			lastUpdated = now
			if added > 0 {
				announcement = "\(newCount(added)) above."
			} else if !quiet {
				announcement = "No new \(source.words.plural)."
			}
			return added
		} catch is CancellationError {
			return 0
		} catch {
			// The posts stay; say why nothing changed, if they asked.
			if !quiet {
				announcement = Self.message(for: error, loading: "new \(source.words.plural)")
			}
			return 0
		}
	}

	/// Adds the unread posts above the saved position after opening there.
	/// Like a refresh, but a long gap stays open at the top for the next
	/// refresh instead of losing the place. Returns how many were added.
	@discardableResult
	public func loadUnreadAbove() async -> Int {
		guard hasUnreadAbovePending, phase == .loaded else { return 0 }
		hasUnreadAbovePending = false
		do {
			let added = try await addNewer(startingOverWhenFarBehind: false)
			now = clock()
			lastUpdated = now
			if added > 0 {
				announcement = "\(newCount(added)) above."
			}
			return added
		} catch {
			// The next refresh tries again; the saved post is still in place.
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
			let page = try await source.load(.page(cursor))
			append(page.items)
			older = page.next
			now = clock()
		} catch is CancellationError {
		} catch {
			olderProblem = Self.message(for: error, loading: "older \(source.words.plural)")
		}
	}

	// MARK: Reading position

	/// The post the person has reached (the top of what they're reading).
	/// Saved once it stays put for a few seconds, so scrolling past posts
	/// doesn't send a save for each one.
	public func reached(_ id: String) {
		guard source.saveReadPosition != nil, phase == .loaded else { return }
		guard id != lastSavedPosition else {
			// Back where the saved position already is: drop a save that was
			// waiting for a post passed on the way.
			pendingPosition = nil
			saveTask?.cancel()
			return
		}
		pendingPosition = id
		saveTask?.cancel()
		let delay = saveDelay
		saveTask = Task { [weak self] in
			try? await Task.sleep(for: delay)
			guard !Task.isCancelled else { return }
			await self?.saveReadPosition()
		}
	}

	/// Saves a waiting position now, for when the app goes to the background.
	public func saveReadPosition() async {
		saveTask?.cancel()
		saveTask = nil
		guard let id = pendingPosition, id != lastSavedPosition, let save = source.saveReadPosition else { return }
		pendingPosition = nil
		do {
			try await save(id)
			lastSavedPosition = id
			savedPositions += 1
		} catch {
			// Background sync: a failure only means the next save carries
			// the position. Nothing to tell the reader.
			if pendingPosition == nil { pendingPosition = id }
		}
	}

	// MARK: Private

	/// "3 new posts", "1 new notification".
	private func newCount(_ count: Int) -> String {
		SpokenText.count(count, "new \(source.words.singular)", "new \(source.words.plural)")
	}

	private var isFailed: Bool {
		if case .failed = phase { return true }
		return false
	}

	/// The saved position, or nil when there's none or it can't be read:
	/// starting at the newest posts beats not starting at all.
	private func savedPosition() async -> String? {
		guard let readPosition = source.readPosition else { return nil }
		return try? await readPosition()
	}

	/// The saved post and the posts older than it below. False when the post
	/// is gone, so the caller starts at the newest.
	private func load(at id: String) async throws -> Bool {
		async let marked = source.item(id)
		async let below = source.load(.olderThan(id))
		let post: Item
		do {
			post = try await marked
		} catch MastodonError.notFound {
			_ = try? await below
			return false
		}
		let page = try await below
		items = [post]
		append(page.items)
		older = page.next
		newer = nil
		olderProblem = nil
		now = clock()
		lastUpdated = now
		phase = .loaded
		return true
	}

	private func replaceWithNewest() async throws {
		let page = try await source.load(.newest)
		items = page.items
		older = page.next
		newer = page.previous
		olderProblem = nil
		now = clock()
		lastUpdated = now
		phase = .loaded
	}

	private func append(_ more: [Item]) {
		let known = Set(items.map(\.id))
		items.append(contentsOf: more.filter { !known.contains($0.id) })
	}

	/// Follows `min_id` pages until there's nothing newer. Each page holds the
	/// posts right after the newest one shown, newest first.
	private func addNewer(startingOverWhenFarBehind: Bool) async throws -> Int {
		guard let top = items.first?.id else {
			try await replaceWithNewest()
			return items.count
		}
		var request = newer.map(FeedRequest.page) ?? .newerThan(top)
		var added = 0
		for _ in 0..<Self.maxNewerPages {
			let page = try await source.load(request)
			let known = Set(items.map(\.id))
			let fresh = page.items.filter { !known.contains($0.id) }
			guard !fresh.isEmpty else { return added }
			items.insert(contentsOf: fresh, at: 0)
			added += fresh.count
			// An empty page carries no Link header, so only move on when the
			// server gave a new cursor.
			guard let next = page.previous else {
				newer = nil
				return added
			}
			newer = next
			request = .page(next)
		}
		guard startingOverWhenFarBehind else { return added }
		let before = Set(items.map(\.id))
		try await replaceWithNewest()
		return items.count { !before.contains($0.id) }
	}

	static func message(for error: any Error, loading what: String) -> String {
		if let error = error as? MastodonError {
			return error.message
		}
		return "Couldn't load \(what). Try again."
	}
}

extension Timeline where Item == Status {
	/// The home timeline of a signed-in account.
	public convenience init(home client: MastodonClient, syncReadPosition: Bool = true) {
		self.init(source: .home(client, syncReadPosition: syncReadPosition))
	}

	/// The posts, by their old name.
	public var statuses: [Status] { items }

	/// What VoiceOver reads for a post.
	public func label(for status: Status, templates: PostTemplates, settings: TextSettings) -> String {
		templates.label(for: status, in: TextEnvironment(settings: settings, now: now))
	}

	/// What the post's row shows on screen.
	public func summary(for status: Status, settings: TextSettings) -> PostSummary {
		PostSummary(status: status, in: TextEnvironment(settings: settings, now: now))
	}
}

extension Timeline where Item == MastodonNotification {
	/// What VoiceOver reads for a notification.
	public func label(for notification: MastodonNotification, templates: PostTemplates, settings: TextSettings) -> String {
		templates.label(for: notification, in: TextEnvironment(settings: settings, now: now))
	}

	/// What the notification's row shows on screen.
	public func summary(for notification: MastodonNotification, settings: TextSettings) -> NotificationSummary {
		NotificationSummary(notification: notification, in: TextEnvironment(settings: settings, now: now))
	}
}

extension Timeline where Item == Conversation {
	/// What VoiceOver reads for a conversation: "Unread", who else is in it
	/// when that's more than the author, then the newest post.
	public func label(for conversation: Conversation, templates: PostTemplates, settings: TextSettings) -> String {
		var parts: [String] = []
		if conversation.unread {
			parts.append("Unread.")
		}
		if let with = Self.others(in: conversation, settings: settings) {
			parts.append("With \(with).")
		}
		if let status = conversation.lastStatus {
			parts.append(templates.label(for: status, in: TextEnvironment(settings: settings, now: now)))
		}
		return parts.joined(separator: " ")
	}

	/// The line above the post on screen: "Unread", "With Anna and Ben".
	public func notice(for conversation: Conversation, settings: TextSettings) -> String {
		let with = Self.others(in: conversation, settings: settings).map { "With \($0)" }
		return [conversation.unread ? "Unread" : nil, with].compactMap(\.self).joined(separator: " · ")
	}

	/// What the newest post's row shows on screen.
	public func summary(for status: Status, settings: TextSettings) -> PostSummary {
		PostSummary(status: status, in: TextEnvironment(settings: settings, now: now))
	}

	/// Marks it read on the server and in the list. Failing is harmless:
	/// it stays unread here and on the server.
	public func markRead(_ conversation: Conversation, client: MastodonClient) async {
		guard conversation.unread else { return }
		var read = conversation
		read.unread = false
		replace(read)
		if (try? await client.markConversationRead(id: conversation.id)) == nil {
			replace(conversation)
		}
	}

	/// The people in it, named, when there's more to say than the author of
	/// the newest post: nil for a conversation with just that one person.
	static func others(in conversation: Conversation, settings: TextSettings) -> String? {
		let author = conversation.lastStatus?.account.id
		guard conversation.accounts.contains(where: { $0.id != author }) else { return nil }
		let names = conversation.accounts.map {
			SpokenText.name($0.displayName, username: $0.username, emoji: settings.emojiInNames)
		}
		switch names.count {
		case 0: return nil
		case 1: return names[0]
		default: return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
		}
	}
}
