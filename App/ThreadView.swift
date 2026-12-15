import ClientModel
import MastodonAPI
import SwiftUI

/// A post in its thread, as one list of posts that all read the same: the
/// posts it answers, the post, the replies. The thread loads first, then the
/// whole list is shown at once, scrolled to the post, with VoiceOver on it.
/// Activating any post opens its details; the others also offer View thread.
struct ThreadView: View {
	@State private var model: PostDetailModel
	@State private var route: Route?
	@State private var threadLoaded = false
	@AccessibilityFocusState private var postFocused: Bool
	private let client: MastodonClient
	private static let currentID = "current"

	init(status: Status, client: MastodonClient) {
		_model = State(initialValue: PostDetailModel(status: status, client: client))
		self.client = client
	}

	var body: some View {
		Group {
			if threadLoaded {
				list
			} else {
				ProgressView("Loading the thread…")
			}
		}
		.task {
			async let refreshed: Void = model.refresh()
			await model.loadThread()
			threadLoaded = true
			await refreshed
		}
		.navigationTitle("Thread")
		.navigationBarTitleDisplayMode(.inline)
		.routes($route, client: client)
	}

	private var list: some View {
		ScrollViewReader { proxy in
			List {
				rows(model.ancestors)
				row(model.status, isCurrent: true)
					.id(Self.currentID)
					.accessibilityFocused($postFocused)
				rows(model.descendants)
				if case .failed(let message) = model.threadPhase {
					VStack(alignment: .leading, spacing: 8) {
						Text(message)
						Button("Try loading the thread again") {
							Task { await model.loadThread() }
						}
					}
				}
			}
			.listStyle(.plain)
			.onAppear {
				proxy.scrollTo(Self.currentID, anchor: .top)
				postFocused = true
			}
		}
	}

	private func rows(_ statuses: [Status]) -> some View {
		ForEach(statuses, id: \.id) { status in
			row(status, isCurrent: false)
		}
	}

	private func row(_ status: Status, isCurrent: Bool) -> some View {
		StatusRow(
			status: status,
			label: model.label(for: status, templates: .default, settings: .default),
			summary: model.summary(for: status, settings: .default),
			opensDetails: true,
			isCurrent: isCurrent
		) {
			route = $0
		}
		.listRowBackground(isCurrent ? Color.accentColor.opacity(0.08) : nil)
	}
}
