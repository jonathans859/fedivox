import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// A timeline on screen, posts or notifications: one VoiceOver element per
/// item, newest first. It opens at the reading position, adds newer items
/// above without moving the reader, loads older ones at the end, and brings
/// VoiceOver back to the item a screen was opened from.
struct TimelineList<Item: TimelineItem, Row: View>: View {
	let timeline: Timeline<Item>
	let client: MastodonClient
	var emptyImage = "text.bubble"
	/// The row for an item, given a way to open another screen.
	@ViewBuilder let row: (Item, @escaping (Route) -> Void) -> Row

	/// Items currently on screen, to find the one at the top before newer
	/// items are inserted above it.
	@State private var visibleIDs: Set<String> = []
	/// The reader's place while newer items go in above it, until the list has
	/// settled around it again.
	@State private var place: ReadingPlace?
	/// True from pulling to refresh until the list has settled.
	@State private var isPulling = false
	/// True while opening at the saved position, when what VoiceOver or the
	/// screen shows isn't what the person chose to read.
	@State private var isRepositioning = false
	/// The item a screen was opened from, until the reader is back on it.
	@State private var openedFrom: String?
	@AccessibilityFocusState private var focusedPost: String?
	/// The last shortcut pressed for a post, handed to that post's row.
	@State private var command: PostCommand?
	/// The screen opened from an item: a post, a profile.
	@State private var route: Route?
	/// Whether the device is online, to retry a failed first load.
	@Environment(\.isOnline) private var isOnline
	@Environment(\.scenePhase) private var scenePhase
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
	@Environment(LiveUpdates.self) private var live: LiveUpdates?
	@Environment(LocalFilters.self) private var localFilters: LocalFilters?
	@Environment(\.feedback) private var feedback

	/// Coming back after this long refreshes the timeline.
	private static var staleAfter: TimeInterval { 5 * 60 }

	var body: some View {
		content
			.task { await timeline.loadIfNeeded() }
			// Live while on screen; catching up when it comes back.
			.task(id: live.map(ObjectIdentifier.init)) {
				if let live {
					await timeline.follow(live)
				}
			}
			.onChange(of: isOnline) { _, online in
				// Back online after the first load failed: try again by itself.
				if online, case .failed = timeline.phase {
					Task { await timeline.loadIfNeeded() }
				}
			}
			.routes($route, client: client)
			.onChange(of: timeline.announcement) { _, announcement in
				// Newer items go above the reading position, out of sight, and
				// a failed refresh changes nothing on screen: say what happened.
				if let announcement {
					var text = AttributedString(announcement)
					text.accessibilitySpeechAnnouncementPriority = .low
					AccessibilityNotification.Announcement(text).post()
					timeline.clearAnnouncement()
				}
			}
	}

	@ViewBuilder
	private var content: some View {
		switch timeline.phase {
		case .initial, .loading:
			ProgressView("Loading \(timeline.words.whole)…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load \(timeline.words.whole)", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await timeline.loadIfNeeded() }
				}
			}
		case .loaded:
			if timeline.items.isEmpty {
				ContentUnavailableView("No \(timeline.words.plural) yet", systemImage: emptyImage, description: Text(timeline.emptyMessage))
					.refreshable { await timeline.refresh() }
			} else {
				list
			}
		}
	}

	private var list: some View {
		ScrollViewReader { proxy in
			List {
				ForEach(timeline.shownItems(local: localFilters), id: \.id) { item in
					row(item) {
						openedFrom = item.id
						route = $0
					}
						.id(item.id)
						.accessibilityFocused($focusedPost, equals: item.id)
						.onAppear {
							visibleIDs.insert(item.id)
							if item.id == timeline.shownItems(local: localFilters).last?.id {
								Task { await timeline.loadOlder() }
							}
						}
						.onDisappear { visibleIDs.remove(item.id) }
						.environment(\.postCommand, command?.target == item.id ? command : nil)
						.environment(\.filterWarning, timeline.verdict(for: item, local: localFilters).warning)
				}
				footer
			}
			.listStyle(.plain)
			.scrollBarHiddenFromVoiceOver()
			.background {
				ShortcutButtons(actions: ShortcutAction.postActions + [.refresh]) { action in
					if action == .refresh {
						Task { await timeline.refresh() }
					} else {
						send(action)
					}
				}
				.disabled(route != nil)
			}
			.onChange(of: route) { _, route in
				// Back from a screen: put the item on screen again, and VoiceOver on
				// it, once the back animation is over.
				guard route == nil, let id = openedFrom else { return }
				Task {
					try? await Task.sleep(for: .milliseconds(400))
					guard self.route == nil else { return }
					proxy.scrollTo(id)
					if voiceOverEnabled {
						focusedPost = id
					}
					openedFrom = nil
				}
			}
			.refreshable {
				isPulling = true
				if await timeline.refresh() == 0 {
					isPulling = false
				}
			}
			.onChange(of: timeline.liveInsertions) {
				feedback?.newPosts()
			}
			.onChange(of: timeline.insertions) { _, insertion in
				// Newer items went in above, whatever brought them. The new rows
				// aren't on screen yet, so this is where the reader is now, not
				// where they were when the loading began. While the list is still
				// settling from the last time, its place still counts.
				guard let id = place?.id ?? readerID else { return }
				let hadFocus = place?.hadFocus ?? (voiceOverEnabled && focusedPost != nil)
				place = ReadingPlace(id: id, hadFocus: hadFocus, insertion: insertion)
			}
			.task(id: place) {
				if let place {
					await settle(at: place, proxy)
				}
			}
			// Runs once when the list appears. Not keyed on the flag: clearing
			// it would cancel this task and the request it's waiting for.
			.task {
				// Opened at the saved reading position, which is the first row,
				// so VoiceOver's first focus lands on it by itself. Once that has
				// settled, put the unread items above it, keeping it in place.
				// What VoiceOver focuses meanwhile isn't the reader's choice and
				// must not move the saved position.
				guard timeline.hasUnreadAbovePending else { return }
				isRepositioning = true
				defer { isRepositioning = false }
				try? await Task.sleep(for: .seconds(1))
				await timeline.loadUnreadAbove()
				try? await Task.sleep(for: .seconds(1))
			}
			// Where the reader is: the item VoiceOver is on, or without
			// VoiceOver the newest item on screen.
			.onChange(of: focusedPost) { _, id in
				if voiceOverEnabled, let id, !isRepositioning, place == nil {
					timeline.reached(id)
				}
			}
			.onChange(of: topVisibleID) { _, id in
				if !voiceOverEnabled, let id, !isRepositioning, place == nil {
					timeline.reached(id)
				}
			}
			.onChange(of: scenePhase) { _, phase in
				switch phase {
				case .active where timeline.isStale(after: Self.staleAfter):
					Task { await timeline.refresh(quiet: true) }
				case .background:
					// Ask for time to finish the save; iOS may otherwise
					// suspend the app before the request has gone out.
					let task = UIApplication.shared.beginBackgroundTask(withName: "Save reading position")
					Task {
						await timeline.saveReadPosition()
						UIApplication.shared.endBackgroundTask(task)
					}
				default:
					break
				}
			}
		}
	}

	/// Hands a post shortcut to the post VoiceOver is on, or without
	/// VoiceOver the newest one on screen.
	private func send(_ action: ShortcutAction) {
		guard let target = voiceOverEnabled ? focusedPost : (focusedPost ?? topVisibleID) else {
			AccessibilityNotification.Announcement("Move to a post first.").post()
			return
		}
		command = PostCommand(target: target, action: action, serial: (command?.serial ?? 0) + 1)
	}

	/// The newest item on screen.
	private var topVisibleID: String? {
		timeline.items.first { visibleIDs.contains($0.id) }?.id
	}

	/// Where the reader is: the item they're coming back to, or the one
	/// VoiceOver is on, or was on before it moved to a bar. Without VoiceOver,
	/// the newest item on screen.
	private var readerID: String? {
		if let openedFrom { return openedFrom }
		if voiceOverEnabled {
			if let focusedPost { return focusedPost }
			if let last = timeline.readingID, visibleIDs.contains(last) { return last }
		}
		return topVisibleID
	}

	/// Puts the list back around the reader's item after items went in above
	/// it, and VoiceOver back on it if the new rows took it elsewhere.
	private func settle(at place: ReadingPlace, _ proxy: ScrollViewProxy) async {
		if isPulling {
			// Scrolling while the refresh spinner is on screen leaves it stuck.
			try? await Task.sleep(for: .milliseconds(400))
		} else {
			await Task.yield()
		}
		guard !Task.isCancelled else { return }
		move(to: place.id, proxy)
		if place.hadFocus {
			try? await Task.sleep(for: .milliseconds(300))
			// Newer items came in meanwhile: their own round takes over.
			guard !Task.isCancelled else { return }
			if let focusedPost, timeline.isBeside(focusedPost, place.id, local: localFilters) {
				// Still there, or the reader swiped on by one: their choice.
				if !isRepositioning {
					timeline.reached(focusedPost)
				}
			} else if route == nil {
				focusedPost = place.id
			}
		}
		isPulling = false
		self.place = nil
	}

	/// Puts an item at the top of the screen without animation.
	private func move(to id: String, _ proxy: ScrollViewProxy) {
		guard timeline.items.contains(where: { $0.id == id }) else { return }
		var transaction = Transaction()
		transaction.disablesAnimations = true
		withTransaction(transaction) {
			proxy.scrollTo(id, anchor: .top)
		}
	}

	/// The end of the list: loading, a failure with a retry, or a button that
	/// loads more for anyone whose scrolling didn't trigger it.
	@ViewBuilder
	private var footer: some View {
		if timeline.isLoadingOlder {
			ProgressView("Loading older \(timeline.words.plural)…")
				.frame(maxWidth: .infinity)
		} else if let problem = timeline.olderProblem {
			Text(problem)
			Button("Try loading older \(timeline.words.plural) again") {
				Task { await timeline.loadOlder() }
			}
		} else if timeline.hasOlder {
			Button("Load older \(timeline.words.plural)") {
				Task { await timeline.loadOlder() }
			}
		}
	}
}

/// Where the reader was when newer items went in above.
private struct ReadingPlace: Equatable {
	var id: String
	/// Whether VoiceOver was on the item, rather than on a bar or off.
	var hadFocus: Bool
	/// Which insertion it's for, so each one settles the list again.
	var insertion: Int
}

extension EnvironmentValues {
	/// Whether the device has a connection.
	@Entry var isOnline = true
}

/// A timeline of posts: Home, a list, a hashtag, bookmarks.
struct StatusTimelineView: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	let timeline: TimelineModel
	let client: MastodonClient

	var body: some View {
		TimelineList(timeline: timeline, client: client) { status, navigate in
			StatusRow(
				status: status,
				label: timeline.label(for: status, templates: appearance?.templates ?? .default, settings: appearance?.text ?? .default),
				summary: timeline.summary(for: status, settings: appearance?.text ?? .default),
				navigate: navigate
			)
		}
	}
}

/// A timeline of posts with its own model: a list, a hashtag, bookmarks.
struct StatusTimelineScreen: View {
	let title: String
	let client: MastodonClient
	@State private var timeline: TimelineModel

	init(_ source: TimelineSource, title: String, client: MastodonClient) {
		self.title = title
		self.client = client
		_timeline = State(initialValue: TimelineModel(source: source))
	}

	var body: some View {
		StatusTimelineView(timeline: timeline, client: client)
			.navigationTitle(title)
			.navigationBarTitleDisplayMode(.inline)
	}
}

/// Any timeline from the Timelines tab, as a tab of its own or opened from
/// the list.
struct TimelineScreen: View {
	let tab: AppTab
	let client: MastodonClient

	var body: some View {
		switch tab.kind {
		case .home:
			StatusTimelineScreen(.home(client), title: tab.title, client: client)
		case .notifications:
			NotificationsScreen(source: .notifications(client), title: tab.title, client: client)
		case .mentions:
			NotificationsScreen(source: .mentions(client), title: tab.title, client: client)
		case .directMessages:
			DirectMessagesScreen(title: tab.title, client: client)
		case .search:
			SearchView(client: client)
		case .timelines, .profile, .settings:
			EmptyView()
		default:
			if let timeline = tab.statusTimeline {
				StatusTimelineScreen(.statuses(timeline, client: client), title: tab.title, client: client)
			}
		}
	}
}
