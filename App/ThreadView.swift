import ClientModel
import MastodonAPI
import SwiftUI

/// A post in its thread, as one list of posts that all read the same: the
/// posts it answers, the post, the replies. The post you came from is shown
/// first, so VoiceOver lands on it, and the earlier posts go above it as soon
/// as both that has happened and they've loaded. Activating any post opens
/// its details; the others also offer View thread.
struct ThreadView: View {
	@State private var model: PostDetailModel
	@State private var route: Route?
	@State private var showsAncestors = false
	@State private var threadLoaded = false
	/// VoiceOver has been on the post (or gave up being asked).
	@State private var landed = false
	/// The post VoiceOver is on: `currentID` for the opened one, else its id.
	@AccessibilityFocusState private var focusedPost: String?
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
					focusedPost = Self.currentID
				}
				try? await Task.sleep(until: opened + .milliseconds(1000))
				landed = true
				placeAncestors(proxy)
			}
			.onChange(of: focusedPost) { _, focused in
				if focused == Self.currentID, !landed {
					landed = true
					placeAncestors(proxy)
				}
			}
		}
		.environment(\.refocusPost, .toggling { id in
			focusedPost = id == model.status.id ? Self.currentID : id
		})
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
			focusedPost = Self.currentID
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
		.accessibilityFocused($focusedPost, equals: isCurrent ? Self.currentID : status.id)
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
