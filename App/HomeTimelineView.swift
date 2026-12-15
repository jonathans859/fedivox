import ClientModel
import MastodonAPI
import SwiftUI

/// The home timeline: one VoiceOver element per post, newest first.
struct HomeTimelineView: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var timeline: TimelineModel
	@State private var confirmingSignOut = false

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
			.onChange(of: timeline.refreshProblem) { _, problem in
				// The posts stay, so nothing on screen changes: say why.
				if let problem {
					AccessibilityNotification.Announcement(problem).post()
					timeline.clearRefreshProblem()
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
		List {
			ForEach(timeline.statuses, id: \.id) { status in
				StatusRow(status: status, label: timeline.label(for: status, templates: .default, settings: .default))
					.onAppear {
						if status.id == timeline.statuses.last?.id {
							Task { await timeline.loadOlder() }
						}
					}
			}
			footer
		}
		.listStyle(.plain)
		.refreshable { await timeline.refresh() }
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
