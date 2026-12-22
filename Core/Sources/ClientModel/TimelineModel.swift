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

	/// The items to list: those your filters hide where this timeline is
	/// shown are left out. They stay in `items`, which paging relies on.
	public var shownItems: [Item] { shownItems(local: nil) }

	/// The items your filters, and this device's, don't hide here.
	public func shownItems(local: LocalFilters?) -> [Item] {
		guard source.filterContext != nil else { return items }
		return items.filter { verdict(for: $0, local: local) != .hide }
	}

	/// What your filters, and this device's, say about an item here.
	public func verdict(for item: Item, local: LocalFilters? = nil) -> FilterVerdict {
		FilterVerdict(item.filterResults(with: local), in: source.filterContext, now: now)
	}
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
	/// Goes up each time items go in above the ones shown, whatever brought
	/// them, in the same step as the items: the list notes the reader's place
	/// then, before the new rows move anything.
	public private(set) var insertions = 0
	/// Goes up each time items arrive by themselves, for the sound.
	public private(set) var liveInsertions = 0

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
	/// The item the reader is on: live updates don't take it away.
	public private(set) var readingID: String?
	/// True while nothing newer than the top item is missing, so a live item
	/// can go straight on top without leaving a gap below it.
	private var isCaughtUp = false
	/// Live items waiting to go in together, oldest first.
	private var pendingLive: [Item] = []
	private var liveTask: Task<Void, Never>?
	/// How long live items gather before going in, so a busy stream moves
	/// the list once in a while instead of with every post.
	private let liveDelay: Duration
	/// The texts rendered for the rows, kept so a redraw doesn't render them
	/// again. Only those this timeline's kind of item uses fill up.
	private let labels = RenderMemo<Item, String>()
	private let postSummaries = RenderMemo<Status, PostSummary>()
	private let notificationSummaries = RenderMemo<MastodonNotification, NotificationSummary>()

	public init(source: TimelineFeed<Item>, saveDelay: Duration = .seconds(3), liveDelay: Duration = .seconds(2), clock: @escaping @Sendable () -> Date = { Date() }) {
		self.source = source
		self.saveDelay = saveDelay
		self.liveDelay = liveDelay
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
				isCaughtUp = false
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
	/// the app) only speaks up when there are new posts, and never starts over
	/// from the newest page: that would take away what the person is reading.
	@discardableResult
	public func refresh(quiet: Bool = false) async -> Int {
		guard phase == .loaded, !isRefreshing else {
			if phase != .loaded { await loadIfNeeded() }
			return 0
		}
		isRefreshing = true
		defer { isRefreshing = false }
		do {
			let added = try await addNewer(startingOverWhenFarBehind: !quiet)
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

	// MARK: Live updates

	/// Keeps the timeline live from its stream until the caller's task ends.
	/// Followed again after being away (another tab, the background), it
	/// first catches up on what it missed meanwhile.
	public func follow(_ live: LiveUpdates) async {
		guard let route = source.live else { return }
		let signals = live.signals(for: route.stream)
		if phase == .loaded {
			await catchUp()
		}
		for await signal in signals {
			switch signal {
			case .event(let event):
				if let change = route.change(event) {
					apply(change)
				}
			case .missedEvents:
				await catchUp()
			}
		}
		liveTask?.cancel()
		liveTask = nil
		pendingLive = []
	}

	/// Applies one live change. New items wait a moment to go in together,
	/// and only while nothing between them and the top is missing; otherwise
	/// the next refresh brings them, in order.
	public func apply(_ change: LiveChange<Item>) {
		guard phase == .loaded else { return }
		switch change {
		case .insert(let item):
			queue(item)
		case .upsert(let item):
			if items.contains(where: { $0.id == item.id }) {
				replace(item)
			} else {
				queue(item)
			}
		case .replace(let item):
			replace(item)
		case .removePost(let id):
			pendingLive.removeAll { $0.shows(post: id) }
			// The item the reader is on stays: taking it away would move
			// VoiceOver somewhere they didn't choose.
			items.removeAll { $0.shows(post: id) && $0.id != readingID }
		}
	}

	/// Brings in what live updates missed, like a quiet refresh, and lets
	/// the list keep its place.
	public func catchUp() async {
		guard phase == .loaded else { return }
		isCaughtUp = false
		if await refresh(quiet: true) > 0 {
			liveInsertions += 1
		}
	}

	private func queue(_ item: Item) {
		guard isCaughtUp, !hasUnreadAbovePending else { return }
		pendingLive.append(item)
		guard liveTask == nil else { return }
		let delay = liveDelay
		liveTask = Task { [weak self] in
			try? await Task.sleep(for: delay)
			guard !Task.isCancelled else { return }
			self?.insertPendingLive()
		}
	}

	private func insertPendingLive() {
		liveTask = nil
		// Moving the list while the refresh spinner shows leaves it stuck:
		// try again once the refresh is over.
		if isRefreshing, let next = pendingLive.popLast() {
			queue(next)
			return
		}
		let known = Set(items.map(\.id))
		var seen = Set<String>()
		// Newest first, like the rest of the list.
		let fresh = pendingLive.reversed().filter { !known.contains($0.id) && seen.insert($0.id).inserted }
		pendingLive = []
		guard phase == .loaded, isCaughtUp, !fresh.isEmpty else { return }
		insertAbove(Array(fresh))
		liveInsertions += 1
	}

	// MARK: Reading position

	/// Whether two items are the same or next to each other in the list: as
	/// far as one swipe goes.
	public func isBeside(_ id: String, _ other: String, local: LocalFilters? = nil) -> Bool {
		let shown = shownItems(local: local)
		guard let first = shown.firstIndex(where: { $0.id == id }),
			let second = shown.firstIndex(where: { $0.id == other })
		else { return false }
		return abs(first - second) <= 1
	}

	/// The post the person has reached (the top of what they're reading).
	/// Saved once it stays put for a few seconds, so scrolling past posts
	/// doesn't send a save for each one.
	public func reached(_ id: String) {
		readingID = id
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
		isCaughtUp = true
		olderProblem = nil
		now = clock()
		lastUpdated = now
		phase = .loaded
	}

	private func append(_ more: [Item]) {
		let known = Set(items.map(\.id))
		items.append(contentsOf: more.filter { !known.contains($0.id) })
	}

	/// Puts items on top, in one step with the signal to keep the place.
	/// Returns how many weren't there yet.
	@discardableResult
	private func insertAbove(_ newItems: [Item]) -> Int {
		let known = Set(items.map(\.id))
		let fresh = newItems.filter { !known.contains($0.id) }
		guard !fresh.isEmpty else { return 0 }
		items.insert(contentsOf: fresh, at: 0)
		insertions += 1
		return fresh.count
	}

	/// Follows `min_id` pages until there's nothing newer. Each page holds the
	/// posts right after the newest one shown, newest first. They go in all
	/// together at the end, so the list moves once, not with every page.
	private func addNewer(startingOverWhenFarBehind: Bool) async throws -> Int {
		guard let top = items.first?.id else {
			try await replaceWithNewest()
			return items.count
		}
		var request = newer.map(FeedRequest.page) ?? .newerThan(top)
		var gathered: [Item] = []
		for _ in 0..<Self.maxNewerPages {
			let page: Page<Item>
			do {
				page = try await source.load(request)
			} catch {
				// What did arrive follows straight on from the top; the next
				// refresh continues after it.
				guard !gathered.isEmpty else { throw error }
				isCaughtUp = false
				return insertAbove(gathered)
			}
			let known = Set(items.map(\.id)).union(gathered.map(\.id))
			let fresh = page.items.filter { !known.contains($0.id) }
			guard !fresh.isEmpty else {
				isCaughtUp = true
				return insertAbove(gathered)
			}
			gathered.insert(contentsOf: fresh, at: 0)
			// An empty page carries no Link header, so only move on when the
			// server gave a new cursor.
			guard let next = page.previous else {
				newer = nil
				isCaughtUp = true
				return insertAbove(gathered)
			}
			newer = next
			request = .page(next)
		}
		guard startingOverWhenFarBehind else {
			isCaughtUp = false
			return insertAbove(gathered)
		}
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
		let context = RenderContext(settings: settings, now: now, templates: templates)
		return labels.value(for: status, id: status.id, in: context) {
			templates.label(for: status, in: context.environment)
		}
	}

	/// What the post's row shows on screen.
	public func summary(for status: Status, settings: TextSettings) -> PostSummary {
		let context = RenderContext(settings: settings, now: now)
		return postSummaries.value(for: status, id: status.id, in: context) {
			PostSummary(status: status, in: context.environment)
		}
	}
}

extension Timeline where Item == MastodonNotification {
	/// What VoiceOver reads for a notification.
	public func label(for notification: MastodonNotification, templates: PostTemplates, settings: TextSettings) -> String {
		let context = RenderContext(settings: settings, now: now, templates: templates)
		return labels.value(for: notification, id: notification.id, in: context) {
			templates.label(for: notification, in: context.environment)
		}
	}

	/// What the notification's row shows on screen.
	public func summary(for notification: MastodonNotification, settings: TextSettings) -> NotificationSummary {
		let context = RenderContext(settings: settings, now: now)
		return notificationSummaries.value(for: notification, id: notification.id, in: context) {
			NotificationSummary(notification: notification, in: context.environment)
		}
	}
}

extension Timeline where Item == Conversation {
	/// What VoiceOver reads for a conversation: "Unread", who else is in it
	/// when that's more than the author, then the newest post.
	public func label(for conversation: Conversation, templates: PostTemplates, settings: TextSettings) -> String {
		let context = RenderContext(settings: settings, now: now, templates: templates)
		return labels.value(for: conversation, id: conversation.id, in: context) {
			var parts: [String] = []
			if conversation.unread {
				parts.append("Unread.")
			}
			if let with = Self.others(in: conversation, settings: settings) {
				parts.append("With \(with).")
			}
			if let status = conversation.lastStatus {
				parts.append(templates.label(for: status, in: context.environment))
			}
			return parts.joined(separator: " ")
		}
	}

	/// The line above the post on screen: "Unread", "With Anna and Ben".
	public func notice(for conversation: Conversation, settings: TextSettings) -> String {
		let with = Self.others(in: conversation, settings: settings).map { "With \($0)" }
		return [conversation.unread ? "Unread" : nil, with].compactMap(\.self).joined(separator: " · ")
	}

	/// What the newest post's row shows on screen.
	public func summary(for status: Status, settings: TextSettings) -> PostSummary {
		let context = RenderContext(settings: settings, now: now)
		return postSummaries.value(for: status, id: status.id, in: context) {
			PostSummary(status: status, in: context.environment)
		}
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
			SpokenText.name(of: $0, settings: settings)
		}
		switch names.count {
		case 0: return nil
		case 1: return names[0]
		default: return names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
		}
	}
}
