import ClientModel
import MastodonAPI
import SwiftUI

/// A post in its thread, as one list of posts that all read the same: the
/// posts it answers, the post, the replies. The thread loads first, then the
/// whole list is shown at once, already at the post, with VoiceOver on it.
/// Activating any post opens its details.
struct ThreadView: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	@State private var model: PostDetailModel
	@State private var route: Route?
	@State private var threadLoaded = false
	/// Only for loads that take a while, so a quick one isn't a flash of
	/// "Loading" that VoiceOver starts reading.
	@State private var showsProgress = false
	@State private var position: String? = Self.currentID
	@AccessibilityFocusState private var postFocused: Bool
	/// VoiceOver is put on the post once per opening, not every time its
	/// row scrolls back into view.
	@State private var focusedOnce = false
	private let client: MastodonClient
	private static let currentID = "current"

	private struct Entry: Identifiable {
		let id: String
		let status: Status
		var isCurrent: Bool { id == ThreadView.currentID }
	}

	init(status: Status, client: MastodonClient) {
		_model = State(initialValue: PostDetailModel(status: status, client: client))
		self.client = client
	}

	var body: some View {
		Group {
			if threadLoaded {
				list
			} else if showsProgress {
				ProgressView("Loading the thread…")
			} else {
				Color.clear
			}
		}
		.task {
			async let refreshed: Void = model.refresh()
			await model.loadThread()
			threadLoaded = true
			await refreshed
		}
		.task {
			try? await Task.sleep(for: .milliseconds(500))
			showsProgress = true
		}
		.navigationTitle("Thread")
		.navigationBarTitleDisplayMode(.inline)
		.routes($route, client: client)
	}

	private var entries: [Entry] {
		model.ancestors.map { Entry(id: $0.id, status: $0) }
			+ [Entry(id: Self.currentID, status: model.status)]
			+ model.descendants.map { Entry(id: $0.id, status: $0) }
	}

	private var list: some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 0) {
				ForEach(entries) { entry in
					row(entry)
				}
				if case .failed(let message) = model.threadPhase {
					VStack(alignment: .leading, spacing: 8) {
						Text(message)
						Button("Try loading the thread again") {
							Task { await model.loadThread() }
						}
					}
					.padding()
				}
			}
			.scrollTargetLayout()
		}
		// Starts at the post rather than scrolling there from the top.
		.scrollPosition(id: $position, anchor: .top)
	}

	@ViewBuilder
	private func row(_ entry: Entry) -> some View {
		let row = StatusRow(
			status: entry.status,
			label: model.label(for: entry.status, templates: appearance?.templates ?? .default, settings: appearance?.text ?? .default),
			summary: model.summary(for: entry.status, settings: appearance?.text ?? .default),
			inThread: true,
			isCurrent: entry.isCurrent
		) {
			route = $0
		}
		.padding(.horizontal)
		.background(entry.isCurrent ? Color.accentColor.opacity(0.08) : Color.clear)
		if entry.isCurrent {
			// Rows are built lazily, so the post's row asks for VoiceOver
			// itself when it exists, rather than the list when it appears.
			row
				.accessibilityFocused($postFocused)
				.onAppear {
					guard !focusedOnce else { return }
					focusedOnce = true
					postFocused = true
				}
		} else {
			row
		}
		Divider()
	}
}
