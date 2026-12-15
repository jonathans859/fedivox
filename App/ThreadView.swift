import ClientModel
import MastodonAPI
import SwiftUI

/// A post in its thread, as one list of posts that all read the same: the
/// posts it answers, the post, the replies. The post you came from is shown
/// first, so VoiceOver lands on it, and the earlier posts go above it as soon
/// as both that has happened and they've loaded. Activating it opens its
/// details; activating another post opens that post's thread.
struct ThreadView: View {
	@State private var model: PostDetailModel
	@State private var route: Route?
	@State private var showsAncestors = false
	@State private var threadLoaded = false
	/// VoiceOver has been on the post (or gave up being asked).
	@State private var landed = false
	@AccessibilityFocusState private var postFocused: Bool
	private let client: MastodonClient
	private static let currentID = "current"

	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	init(status: Status, client: MastodonClient) {
		_model = State(initialValue: PostDetailModel(status: status, client: client))
		self.client = client
	}

	var body: some View {
		ScrollViewReader { proxy in
			List {
				if showsAncestors {
					rows(model.ancestors)
				}
				row(model.status, isCurrent: true)
					.id(Self.currentID)
					.accessibilityFocused($postFocused)
				rows(model.descendants)
				threadStatus
			}
			.listStyle(.plain)
			.task {
				async let refreshed: Void = model.refresh()
				await model.loadThread()
				threadLoaded = true
				placeAncestors(proxy)
				await refreshed
			}
			.task {
				// The post is the first row, so VoiceOver usually lands on it by
				// itself. If it starts elsewhere, ask for the post once the
				// opening animation is over (asked during it, VoiceOver ignores
				// the app), then twice more.
				guard voiceOverEnabled else { return }
				let opened = ContinuousClock.now
				for wait in [350, 600, 850] {
					try? await Task.sleep(until: opened + .milliseconds(wait))
					if Task.isCancelled || landed { return }
					postFocused = true
				}
				try? await Task.sleep(until: opened + .milliseconds(1000))
				landed = true
				placeAncestors(proxy)
			}
			.onChange(of: postFocused) { _, focused in
				if focused, !landed {
					landed = true
					placeAncestors(proxy)
				}
			}
		}
		.navigationTitle("Thread")
		.navigationBarTitleDisplayMode(.inline)
		.routes($route, client: client)
	}

	/// Puts the earlier posts above the current one once they've loaded and,
	/// with VoiceOver, once it's on the post, so its first focus isn't one of
	/// them. Scrolled so the post stays where it was.
	private func placeAncestors(_ proxy: ScrollViewProxy) {
		guard threadLoaded, !showsAncestors, !model.ancestors.isEmpty, landed || !voiceOverEnabled else { return }
		var transaction = Transaction()
		transaction.disablesAnimations = true
		withTransaction(transaction) {
			showsAncestors = true
			proxy.scrollTo(Self.currentID, anchor: .top)
		}
		if voiceOverEnabled {
			postFocused = true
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
			isCurrent: isCurrent
		) {
			route = $0
		}
		.listRowBackground(isCurrent ? Color.accentColor.opacity(0.08) : nil)
	}

	/// Only while the replies load or when they couldn't be.
	@ViewBuilder
	private var threadStatus: some View {
		switch model.threadPhase {
		case .loading:
			ProgressView("Loading the thread…")
				.frame(maxWidth: .infinity)
		case .failed(let message):
			VStack(alignment: .leading, spacing: 8) {
				Text(message)
				Button("Try loading the thread again") {
					Task { await model.loadThread() }
				}
			}
		case .loaded:
			EmptyView()
		}
	}
}
