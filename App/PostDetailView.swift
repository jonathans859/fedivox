import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// A post and its thread as one list: the posts it answers, the post, the
/// replies. The post is drawn in full (picture and name, text with its links
/// in place, pictures, poll, link preview, time, counts, buttons). With
/// VoiceOver it's one element like the posts around it, with everything else
/// as named actions. It's shown first, so VoiceOver lands on it, and the
/// earlier posts go above it as soon as both have happened.
struct PostDetailView: View {
	@State private var model: PostDetailModel
	@State private var revealed: Bool
	/// The screen opened from here: a profile, a list, another post.
	@State private var route: Route?
	@State private var showsAncestors = false
	@State private var threadLoaded = false
	/// VoiceOver has been on the post (or gave up being asked).
	@State private var landed = false
	@AccessibilityFocusState private var postFocused: Bool
	@State private var showingLinks = false
	@State private var choosingProfile = false
	private let client: MastodonClient
	private static let openedID = "opened"

	@Environment(Interactions.self) private var interactions: Interactions?
	@Environment(\.compose) private var compose
	@Environment(\.openURL) private var openURL
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	init(status: Status, client: MastodonClient) {
		let model = PostDetailModel(status: status, client: client)
		_model = State(initialValue: model)
		_revealed = State(initialValue: !model.detail(settings: .default).startsHidden)
		self.client = client
	}

	var body: some View {
		let detail = model.detail(settings: .default, interactions: interactions)
		ScrollViewReader { proxy in
			ScrollView {
				LazyVStack(alignment: .leading, spacing: 0) {
					if showsAncestors {
						threadRows(model.ancestors)
					}
					openedPost(detail)
						.padding()
						.id(Self.openedID)
						.accessibilityFocused($postFocused)
					Divider()
					threadStatus
					threadRows(model.descendants)
				}
			}
			.task {
				async let refreshed: Void = model.refresh()
				await model.loadThread()
				threadLoaded = true
				placeAncestors(proxy)
				await refreshed
			}
			.task {
				// The post is the first element, so VoiceOver usually lands on
				// it by itself. If it starts elsewhere, ask for the post once
				// the opening animation is over (asked during it, VoiceOver
				// ignores the app), then twice more.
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
		.navigationTitle("Post")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				ShareMenu(url: detail.url)
			}
		}
		.routes($route, client: client)
		.confirmationDialog("Links", isPresented: $showingLinks) {
			ForEach(links.indices, id: \.self) { index in
				if let url = links[index].url {
					Button(links[index].title) { openURL(url) }
				}
			}
		}
		.confirmationDialog("Whose profile?", isPresented: $choosingProfile) {
			ForEach(people, id: \.self) { person in
				Button(person.label) { route = .profile(person.target) }
			}
		}
	}

	/// Puts the earlier posts above the opened one once they've loaded and,
	/// with VoiceOver, once it's on the post, so its first focus isn't one
	/// of them. Scrolled so the post stays where it was.
	private func placeAncestors(_ proxy: ScrollViewProxy) {
		guard threadLoaded, !showsAncestors, !model.ancestors.isEmpty, landed || !voiceOverEnabled else { return }
		var transaction = Transaction()
		transaction.disablesAnimations = true
		withTransaction(transaction) {
			showsAncestors = true
			proxy.scrollTo(Self.openedID, anchor: .top)
		}
		if voiceOverEnabled {
			postFocused = true
		}
	}

	// MARK: The post for VoiceOver

	/// One element with VoiceOver: the post as its template reads it, then
	/// when and how it was posted and its counts. Everything it offers is a
	/// named action. Without VoiceOver its parts stay separate, so touch,
	/// Voice Control and Switch Control reach every button.
	@ViewBuilder
	private func openedPost(_ detail: PostDetail) -> some View {
		if voiceOverEnabled {
			post(detail)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(spokenPost(detail))
				.accessibilityAction(.default) {
					if detail.contentWarning != nil {
						revealed.toggle()
					}
				}
				// Listed in reverse order of declaration: Reply first.
				.accessibilityActions {
					if let url = detail.url {
						Button("Copy link") {
							UIPasteboard.general.url = url
							AccessibilityNotification.Announcement("Link copied.").post()
						}
						Button("Open in browser") { openURL(url) }
					}
					if !links.isEmpty {
						Button("Open links") { showingLinks = true }
					}
					Button(people.count == 1 ? "View profile" : "View profiles") { viewProfile() }
					if detail.favourites.count > 0 {
						Button("Favourited by") { route = .favouritedBy(model.status) }
					}
					if detail.boosts.count > 0 {
						Button("Boosted by") { route = .boostedBy(model.status) }
					}
					if detail.contentWarning != nil {
						Button(revealed ? "Hide text" : "Show text") { revealed.toggle() }
					}
					if let interactions {
						Button(Interaction.bookmark.actionName(isOn: interactions.isOn(.bookmark, for: model.status))) { act(.bookmark, in: interactions) }
						Button(Interaction.favourite.actionName(isOn: interactions.isOn(.favourite, for: model.status))) { act(.favourite, in: interactions) }
						if Interactions.canBoost(model.status) {
							Button(Interaction.boost.actionName(isOn: interactions.isOn(.boost, for: model.status))) { act(.boost, in: interactions) }
						}
					}
					if let compose {
						Button("Reply") { compose(replyingTo: model.status) }
					}
				}
				.accessibilityIdentifier("openedPost")
		} else {
			post(detail)
		}
	}

	/// "Alice, …text…. Posted 8:55 AM. Public. 2 replies and 1 reply to them.
	/// 3 boosts. 5 favourites."
	private func spokenPost(_ detail: PostDetail) -> String {
		var parts = [model.label(for: model.status, templates: .default, settings: .default)]
		if model.isDeleted {
			parts.insert("This post has been deleted.", at: 0)
		}
		parts += detail.facts
		parts.append(model.threadPhase == .loaded ? model.repliesHeading : detail.replies)
		parts.append(detail.boosts.text)
		parts.append(detail.favourites.text)
		return parts.map { $0.hasSuffix(".") ? $0 : "\($0)." }.joined(separator: " ")
	}

	private var people: [PersonChoice] {
		PersonChoice.people(in: model.status, settings: .default)
	}

	private func viewProfile() {
		if people.count == 1, let only = people.first {
			route = .profile(only.target)
		} else {
			choosingProfile = true
		}
	}

	private var links: [PostText.Link] {
		let shown = model.status.displayed
		return PostText(html: shown.content, mentions: shown.mentions).links.filter { $0.url != nil }
	}

	/// From a named action: nothing on screen speaks the result, so it's said.
	private func act(_ interaction: Interaction, in interactions: Interactions) {
		let status = model.status
		Task {
			if let said = await interactions.toggle(interaction, on: status) {
				AccessibilityNotification.Announcement(said).post()
			}
		}
	}

	// MARK: The post

	private func post(_ detail: PostDetail) -> some View {
		VStack(alignment: .leading, spacing: 12) {
			if model.isDeleted {
				Label("This post has been deleted.", systemImage: "trash")
					.font(.subheadline.weight(.semibold))
			}
			if let booster = detail.booster, let account = detail.boosterAccount {
				Button {
					route = .profile(.local(account))
				} label: {
					Label(booster, systemImage: "arrow.2.squarepath")
						.font(.footnote.weight(.medium))
						.frame(minHeight: 44, alignment: .leading)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.foregroundStyle(Color.subtle)
			}
			author(detail)
			if let replyTo = detail.replyTo {
				Text(replyTo)
					.font(.footnote)
					.foregroundStyle(Color.subtle)
			}
			if let warning = detail.contentWarning {
				contentWarning(warning)
			}
			if revealed {
				ForEach(Array(detail.paragraphs.enumerated()), id: \.offset) { _, paragraph in
					LinkedText(text: paragraph, mentions: detail.mentions) { route = $0 }
						.font(.body)
				}
				if let quote = detail.quote {
					quoteBox(quote)
				}
				attachments(detail.media)
				if let poll = detail.poll {
					pollBox(poll)
				}
				if let card = detail.card {
					cardBox(card)
				}
			}
			Text(detail.facts.joined(separator: " "))
				.font(.footnote)
				.foregroundStyle(Color.subtle)
			Divider()
			countsBar(detail)
			actionsBar
		}
	}

	/// Picture, name and handle: opens the author's profile. It's also the
	/// heading the rotor jumps to.
	private func author(_ detail: PostDetail) -> some View {
		Button {
			route = .profile(.local(detail.authorAccount))
		} label: {
			HStack(spacing: 12) {
				Avatar(url: detail.authorAccount.pictureURL, initial: detail.authorInitial, size: 52)
				VStack(alignment: .leading, spacing: 2) {
					Text(detail.authorName)
						.font(.headline)
					Text(detail.authorHandle)
						.font(.subheadline)
						.foregroundStyle(Color.subtle)
				}
				Spacer(minLength: 0)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(detail.author)
		.accessibilityAddTraits([.isHeader, .isButton])
		.accessibilityIdentifier("author")
	}

	/// The warning, and a button that shows or hides what it covers. The
	/// value says which, and VoiceOver speaks its change by itself.
	private func contentWarning(_ warning: String) -> some View {
		Button {
			revealed.toggle()
		} label: {
			VStack(alignment: .leading, spacing: 6) {
				Label(warning, systemImage: "exclamationmark.triangle")
					.font(.body.weight(.semibold))
				Text(revealed ? "Show less" : "Show more")
					.font(.subheadline.weight(.medium))
					.foregroundStyle(Color.accentColor)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(12)
			.background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
		}
		.buttonStyle(.plain)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Content warning: \(warning)")
		.accessibilityValue(revealed ? "Text shown" : "Text hidden")
		.accessibilityAddTraits(.isButton)
	}

	@ViewBuilder
	private func quoteBox(_ quote: PostDetail.QuotedPost) -> some View {
		let box = Text(quote.label)
			.font(.callout)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(12)
			.overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(uiColor: .separator)))
		if let quoted = quote.status {
			Button { route = .post(quoted) } label: { box }
				.buttonStyle(.plain)
		} else {
			box
		}
	}

	@ViewBuilder
	private func attachments(_ media: [PostDetail.Attachment]) -> some View {
		if !media.isEmpty {
			LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
				ForEach(media) { attachment in
					Button {
						if let url = attachment.url { openURL(url) }
					} label: {
						AttachmentPreview(attachment: attachment)
					}
					.buttonStyle(.plain)
					.disabled(attachment.url == nil)
					.accessibilityLabel(attachment.label)
				}
			}
		}
	}

	private func pollBox(_ poll: PostDetail.PollResults) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			ForEach(Array(poll.options.enumerated()), id: \.offset) { _, option in
				VStack(alignment: .leading, spacing: 4) {
					HStack {
						Text(option.title)
							.fontWeight(option.isOwnVote ? .semibold : .regular)
						if option.isOwnVote {
							Image(systemName: "checkmark.circle.fill")
								.foregroundStyle(Color.accentColor)
						}
						Spacer()
						if let share = option.share {
							Text(share.formatted(.percent.precision(.fractionLength(0))))
								.foregroundStyle(Color.subtle)
						}
					}
					if let share = option.share {
						ProgressView(value: share)
					}
				}
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(option.text)
			}
			Text(poll.summary)
				.font(.footnote)
				.foregroundStyle(Color.subtle)
		}
		.padding(12)
		.background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
	}

	private func cardBox(_ card: PostDetail.Card) -> some View {
		Button {
			if let url = card.url { openURL(url) }
		} label: {
			VStack(alignment: .leading, spacing: 4) {
				Text(card.title).font(.headline)
				if !card.description.isEmpty {
					Text(card.description)
						.font(.subheadline)
						.foregroundStyle(Color.subtle)
						.lineLimit(3)
				}
				if let host = card.url?.host() {
					Text(host)
						.font(.footnote)
						.foregroundStyle(Color.subtle)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(12)
			.overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(uiColor: .separator)))
		}
		.buttonStyle(.plain)
		.disabled(card.url == nil)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isLink)
	}

	/// Boost, favourite and bookmark, as buttons that stay pressed. VoiceOver
	/// reads whether each is on, so only a failure is announced.
	@ViewBuilder
	private var actionsBar: some View {
		if let interactions {
			HStack(spacing: 0) {
				if let compose {
					Button { compose(replyingTo: model.status) } label: {
						VStack(spacing: 4) {
							Image(systemName: "arrowshape.turn.up.left")
							Text("Reply")
						}
						.frame(maxWidth: .infinity, minHeight: 44)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.accessibilityElement(children: .ignore)
					.accessibilityLabel("Reply")
					.accessibilityAddTraits(.isButton)
				}
				if Interactions.canBoost(model.status) {
					actionToggle(.boost, in: interactions, title: "Boost", systemImage: "arrow.2.squarepath", onImage: "arrow.2.squarepath", tint: .green)
				}
				actionToggle(.favourite, in: interactions, title: "Favourite", systemImage: "star", onImage: "star.fill", tint: .orange)
				actionToggle(.bookmark, in: interactions, title: "Bookmark", systemImage: "bookmark", onImage: "bookmark.fill", tint: .accentColor)
			}
			.font(.footnote)
		}
	}

	private func actionToggle(_ interaction: Interaction, in interactions: Interactions, title: String, systemImage: String, onImage: String, tint: Color) -> some View {
		let isOn = interactions.isOn(interaction, for: model.status)
		return Toggle(isOn: Binding(get: { isOn }, set: { _ in toggle(interaction, in: interactions) })) {
			VStack(spacing: 4) {
				Image(systemName: isOn ? onImage : systemImage)
					.foregroundStyle(isOn ? tint : Color.primary)
				Text(title)
			}
			.frame(maxWidth: .infinity, minHeight: 44)
			.contentShape(Rectangle())
		}
		.toggleStyle(.button)
		.buttonStyle(.plain)
	}

	private func toggle(_ interaction: Interaction, in interactions: Interactions) {
		let status = model.status
		Task {
			let wasOn = interactions.isOn(interaction, for: status)
			let said = await interactions.toggle(interaction, on: status)
			// Success shows in the button's own state; a refusal turns it back
			// without a word, so that's said.
			if let said, interactions.isOn(interaction, for: status) == wasOn {
				AccessibilityNotification.Announcement(said).post()
			}
		}
	}

	/// Replies, boosts and favourites side by side. Boosts and favourites
	/// open the list of who did it.
	private func countsBar(_ detail: PostDetail) -> some View {
		HStack(spacing: 0) {
			countItem(detail.replies, count: model.status.displayed.repliesCount, systemImage: "bubble.left", route: nil)
			countItem(detail.boosts.text, count: detail.boosts.count, systemImage: "arrow.2.squarepath", route: .boostedBy(model.status))
				.accessibilityIdentifier("boosts")
			countItem(detail.favourites.text, count: detail.favourites.count, systemImage: "star", route: .favouritedBy(model.status))
		}
		.font(.subheadline)
	}

	@ViewBuilder
	private func countItem(_ text: String, count: Int, systemImage: String, route target: Route?) -> some View {
		let label = VStack(spacing: 4) {
			Image(systemName: systemImage)
			Text(count.formatted())
				.fontWeight(.medium)
		}
		.frame(maxWidth: .infinity, minHeight: 44)
		.contentShape(Rectangle())
		if let target, count > 0 {
			Button { route = target } label: { label }
				.buttonStyle(.plain)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(text)
				.accessibilityAddTraits(.isButton)
		} else {
			label
				.foregroundStyle(Color.subtle)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(text)
		}
	}

	// MARK: The thread

	/// Only while the replies load or when they couldn't be.
	@ViewBuilder
	private var threadStatus: some View {
		switch model.threadPhase {
		case .loading:
			ProgressView("Loading the thread…")
				.frame(maxWidth: .infinity)
				.padding()
		case .failed(let message):
			VStack(alignment: .leading, spacing: 8) {
				Text(message)
				Button("Try loading the thread again") {
					Task { await model.loadThread() }
				}
			}
			.padding()
		case .loaded:
			EmptyView()
		}
	}

	private func threadRows(_ statuses: [Status]) -> some View {
		ForEach(statuses, id: \.id) { status in
			StatusRow(
				status: status,
				label: model.label(for: status, templates: .default, settings: .default),
				summary: model.summary(for: status, settings: .default)
			) {
				route = $0
			}
			.padding(.horizontal)
			Divider()
		}
	}
}

/// An attachment's picture, with a play symbol for what plays. A missing
/// picture shows the kind of attachment instead.
private struct AttachmentPreview: View {
	let attachment: PostDetail.Attachment

	var body: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 10)
				.fill(Color(uiColor: .secondarySystemBackground))
			if let preview = attachment.preview {
				AsyncImage(url: preview) { phase in
					if let image = phase.image {
						image.resizable().scaledToFill()
					}
				}
			} else {
				Image(systemName: attachment.plays ? "play.rectangle" : "photo")
					.font(.title)
					.foregroundStyle(Color.subtle)
			}
			if attachment.plays {
				Image(systemName: "play.circle.fill")
					.font(.largeTitle)
					.foregroundStyle(.white, .black.opacity(0.5))
			}
		}
		.frame(height: 160)
		.frame(maxWidth: .infinity)
		.clipShape(RoundedRectangle(cornerRadius: 10))
	}
}
