import ClientModel
import MastodonAPI
import SwiftUI

/// The home timeline: one VoiceOver element per post, newest first.
struct HomeTimelineView: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var timeline: TimelineModel
	@State private var confirmingSignOut = false
	/// Posts currently on screen, to find the one at the top before newer
	/// posts are inserted above it.
	@State private var visibleIDs: Set<String> = []
	@Environment(\.scenePhase) private var scenePhase

	/// Coming back after this long refreshes the timeline.
	private static let staleAfter: TimeInterval = 5 * 60

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		_timeline = State(initialValue: TimelineModel(home: account.client(transport: services.transport, userAgent: services.userAgent)))
	}

	var body: some View {
		content
			.navigationTitle("Home")
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Menu {
						Button("Sign out of \(account.handle)", role: .destructive) {
							confirmingSignOut = true
						}
					} label: {
						Label("Account", systemImage: "person.crop.circle")
					}
				}
			}
			.confirmationDialog("Sign out of \(account.handle)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
				Button("Sign out", role: .destructive) {
					Task { try? await services.signOut(account) }
				}
			}
			.task { await timeline.loadIfNeeded() }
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
					StatusRow(status: status, label: timeline.label(for: status, templates: .default, settings: .default))
						.id(status.id)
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
			.refreshable { await refreshKeepingPosition(proxy) }
			.onChange(of: scenePhase) { _, phase in
				if phase == .active, timeline.isStale(after: Self.staleAfter) {
					Task { await refreshKeepingPosition(proxy, quiet: true) }
				}
			}
		}
	}

	/// Adds newer posts above and keeps the post that was at the top where it
	/// was, so reading carries on from the same place. VoiceOver focus stays
	/// on its post by itself; this keeps the screen from jumping too.
	private func refreshKeepingPosition(_ proxy: ScrollViewProxy, quiet: Bool = false) async {
		let anchor = timeline.statuses.first { visibleIDs.contains($0.id) }?.id
		let added = await timeline.refresh(quiet: quiet)
		guard added > 0, let anchor, timeline.statuses.contains(where: { $0.id == anchor }) else { return }
		var transaction = Transaction()
		transaction.disablesAnimations = true
		withTransaction(transaction) {
			proxy.scrollTo(anchor, anchor: .top)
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
