import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// The home timeline: one VoiceOver element per post, newest first.
struct HomeTimelineView: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var timeline: TimelineModel
	@State private var confirmingSignOut = false
	/// Posts currently on screen, to find the one at the top before newer
	/// posts are inserted above it.
	@State private var visibleIDs: Set<String> = []
	/// The post to return to once the refresh spinner has gone.
	@State private var anchorAfterRefresh: String?
	/// True while opening at the saved position, when what VoiceOver or the
	/// screen shows isn't what the person chose to read.
	@State private var isRepositioning = false
	@State private var showingSettings = false
	/// The post a screen was opened from, to return to.
	@State private var openedFrom: String?
	@AccessibilityFocusState private var focusedPost: String?
	/// The screen opened from a post: the post itself, a profile.
	@State private var route: Route?
	private let client: MastodonClient
	@Environment(\.compose) private var compose
	@Environment(\.scenePhase) private var scenePhase
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	/// Coming back after this long refreshes the timeline.
	private static let staleAfter: TimeInterval = 5 * 60

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		let client = account.client(transport: services.transport, userAgent: services.userAgent)
		self.client = client
		_timeline = State(initialValue: TimelineModel(home: client))
	}

	var body: some View {
		content
			.navigationTitle("Home")
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						compose?()
					} label: {
						Label("New post", systemImage: "square.and.pencil")
					}
					.keyboardShortcut("n", modifiers: .command)
				}
				ToolbarItem(placement: .topBarTrailing) {
					Menu {
						Button("Settings") { showingSettings = true }
						Button("Sign out of \(account.handle)", role: .destructive) {
							confirmingSignOut = true
						}
						// Which build is running, for testers.
						Text(services.versionDescription)
					} label: {
						Label("Account", systemImage: "person.crop.circle")
					}
				}
			}
			.sheet(isPresented: $showingSettings) {
				SettingsView(settings: services.settings, versionDescription: services.versionDescription)
			}
			.confirmationDialog("Sign out of \(account.handle)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
				Button("Sign out", role: .destructive) {
					Task { try? await services.signOut(account) }
				}
			}
			.task { await timeline.loadIfNeeded() }
			.onChange(of: services.isOnline) { _, online in
				// Back online after the first load failed: try again by itself.
				if online, case .failed = timeline.phase {
					Task { await timeline.loadIfNeeded() }
				}
			}
			.routes($route, client: client)
			.onChange(of: timeline.announcement) { _, announcement in
				// Newer posts go above the reading position, out of sight, and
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
			ProgressView("Loading the timeline…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load the timeline", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await timeline.loadIfNeeded() }
				}
			}
		case .loaded:
			if timeline.statuses.isEmpty {
				ContentUnavailableView("No posts yet", systemImage: "text.bubble", description: Text(TimelineModel.emptyMessage))
					.refreshable { await timeline.refresh() }
			} else {
				list
			}
		}
	}

	private var list: some View {
		ScrollViewReader { proxy in
			List {
				ForEach(timeline.statuses, id: \.id) { status in
					StatusRow(
						status: status,
						label: timeline.label(for: status, templates: .default, settings: .default),
						summary: timeline.summary(for: status, settings: .default)
					) {
						openedFrom = status.id
						route = $0
					}
						.id(status.id)
						.accessibilityFocused($focusedPost, equals: status.id)
						.onAppear {
							visibleIDs.insert(status.id)
							if status.id == timeline.statuses.last?.id {
								Task { await timeline.loadOlder() }
							}
						}
						.onDisappear { visibleIDs.remove(status.id) }
				}
				footer
			}
			.listStyle(.plain)
			.onChange(of: route) { _, route in
				// Back from a post: put it on screen again, and VoiceOver on
				// it, once the back animation is over.
				guard route == nil, let id = openedFrom else { return }
				Task {
					try? await Task.sleep(for: .milliseconds(400))
					proxy.scrollTo(id)
					if voiceOverEnabled {
						focusedPost = id
					}
				}
			}
			.refreshable {
				// Only the loading happens while the spinner shows. Moving back
				// to the reading position waits until it has gone: scrolling
				// while it's still on screen leaves it stuck there.
				let anchor = topVisibleID
				if await timeline.refresh() > 0, let anchor {
					anchorAfterRefresh = anchor
				}
			}
			.task(id: anchorAfterRefresh) {
				guard let anchor = anchorAfterRefresh else { return }
				try? await Task.sleep(for: .milliseconds(400))
				move(to: anchor, proxy)
				anchorAfterRefresh = nil
			}
			// Runs once when the list appears. Not keyed on the flag: clearing
			// it would cancel this task and the request it's waiting for.
			.task {
				// Opened at the saved reading position, which is the first row,
				// so VoiceOver's first focus lands on it by itself. Once that has
				// settled, put the unread posts above it, keeping it in place.
				// What VoiceOver focuses meanwhile isn't the reader's choice and
				// must not move the saved position.
				guard timeline.hasUnreadAbovePending, let position = timeline.statuses.first?.id else { return }
				isRepositioning = true
				defer { isRepositioning = false }
				try? await Task.sleep(for: .seconds(1))
				if await timeline.loadUnreadAbove() > 0 {
					move(to: position, proxy)
				}
				try? await Task.sleep(for: .seconds(1))
			}
			// Where the reader is: the post VoiceOver is on, or without
			// VoiceOver the newest post on screen.
			.onChange(of: focusedPost) { _, id in
				if voiceOverEnabled, let id, !isRepositioning {
					timeline.reached(id)
				}
			}
			.onChange(of: topVisibleID) { _, id in
				if !voiceOverEnabled, let id, !isRepositioning, anchorAfterRefresh == nil {
					timeline.reached(id)
				}
			}
			.onChange(of: scenePhase) { _, phase in
				switch phase {
				case .active where timeline.isStale(after: Self.staleAfter):
					Task {
						let anchor = topVisibleID
						if await timeline.refresh(quiet: true) > 0, let anchor {
							move(to: anchor, proxy)
						}
					}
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

	/// The newest post on screen: where the reader is.
	private var topVisibleID: String? {
		timeline.statuses.first { visibleIDs.contains($0.id) }?.id
	}

	/// Puts a post at the top of the screen without animation. VoiceOver focus
	/// stays on its post by itself; this keeps the screen in step.
	private func move(to id: String, _ proxy: ScrollViewProxy) {
		guard timeline.statuses.contains(where: { $0.id == id }) else { return }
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
			ProgressView("Loading older posts…")
				.frame(maxWidth: .infinity)
		} else if let problem = timeline.olderProblem {
			Text(problem)
			Button("Try loading older posts again") {
				Task { await timeline.loadOlder() }
			}
		} else if timeline.hasOlder {
			Button("Load older posts") {
				Task { await timeline.loadOlder() }
			}
		}
	}
}
