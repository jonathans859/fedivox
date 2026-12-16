import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// One post's details on its own screen, without its thread: picture and
/// name, the text with its links in place, pictures, poll, link preview, the
/// time, the counts and the buttons. For VoiceOver each part is its own
/// element, in reading order. The thread has its own screen (`ThreadView`).
struct PostDetailView: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	@State private var model: PostDetailModel
	/// Shown or hidden by the person; until then, as the content warning
	/// setting says.
	@State private var revealChoice: Bool?
	/// The screen opened from here: a profile, a list, another post.
	@State private var route: Route?
	/// Pictures full screen.
	@State private var viewing: ViewerRequest?
	/// The video, GIF or audio playing, held until it's closed.
	@State private var playback: MediaPlayback?
	/// The poll options chosen, before voting.
	@State private var chosen: Set<Int> = []
	@State private var voting = false
	private let client: MastodonClient
	/// False when opened from the post's own thread.
	private let offersThread: Bool

	@Environment(Interactions.self) private var interactions: Interactions?
	@Environment(\.compose) private var compose
	@Environment(\.feedback) private var feedback
	@Environment(\.openURL) private var openURL

	init(status: Status, client: MastodonClient, offersThread: Bool = true) {
		let model = PostDetailModel(status: status, client: client)
		_model = State(initialValue: model)
		self.client = client
		self.offersThread = offersThread
	}

	private var revealed: Bool {
		revealChoice ?? !model.detail(settings: appearance?.text ?? .default).startsHidden
	}

	var body: some View {
		let detail = model.detail(settings: appearance?.text ?? .default, interactions: interactions)
		ScrollView {
			post(detail)
				.padding()
				.frame(maxWidth: .infinity, alignment: .leading)
		}
		.navigationTitle("Post details")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if offersThread {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						route = .thread(model.status)
					} label: {
						Label("View thread", systemImage: "text.bubble")
					}
				}
			}
			ToolbarItem(placement: .topBarTrailing) {
				ShareMenu(url: detail.url)
			}
		}
		.background {
			ShortcutButtons(actions: [.reply, .boost, .quote, .favourite, .bookmark, .viewProfile, .viewThread, .openInBrowser, .copyLink]) { perform($0) }
				.disabled(route != nil || viewing != nil)
		}
		.task { await model.refresh() }
		.routes($route, client: client)
		.fullScreenCover(item: $viewing) { ImageViewer(request: $0) }
	}

	/// A keyboard shortcut, for this post.
	private func perform(_ action: ShortcutAction) {
		let shown = model.status.displayed
		let url = shown.url ?? URL(string: shown.uri)
		switch action {
		case .reply:
			compose?(replyingTo: model.status)
		case .quote:
			if let compose, model.status.quotePermission != .none {
				compose(quoting: model.status)
			} else {
				refuse("This post can't be quoted.")
			}
		case .boost:
			if Interactions.canBoost(model.status) {
				toggleByKey(.boost)
			} else {
				refuse("This post can't be boosted.")
			}
		case .favourite:
			toggleByKey(.favourite)
		case .bookmark:
			toggleByKey(.bookmark)
		case .viewProfile:
			route = .profile(.local(shown.account))
		case .viewThread:
			route = .thread(model.status)
		case .openInBrowser:
			if let url { openURL(url) }
		case .copyLink:
			if let url {
				UIPasteboard.general.url = url
				AccessibilityNotification.Announcement("Link copied.").post()
			}
		default:
			break
		}
	}

	/// Like the buttons, but VoiceOver may be anywhere, so the result is
	/// always said.
	private func toggleByKey(_ interaction: Interaction) {
		guard let interactions else { return }
		let status = model.status
		Task {
			let wasOn = interactions.isOn(interaction, for: status)
			let said = await interactions.toggle(interaction, on: status)
			if interactions.isOn(interaction, for: status) != wasOn {
				feedback?.done()
			} else {
				feedback?.failed()
			}
			if let said {
				AccessibilityNotification.Announcement(said).post()
			}
		}
	}

	private func refuse(_ reason: String) {
		feedback?.failed()
		AccessibilityNotification.Announcement(reason).post()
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
			revealChoice = !revealed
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
			Button { route = .thread(quoted) } label: { box }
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
						open(attachment, in: media)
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

	/// Pictures open in the viewer, paging through the post's pictures;
	/// video, GIFs and audio in the system player.
	private func open(_ attachment: PostDetail.Attachment, in media: [PostDetail.Attachment]) {
		guard let url = attachment.url else { return }
		guard !attachment.plays else {
			playback?.finish()
			let player = MediaPlayback(url: url, loops: attachment.loops)
			playback = player
			player.present()
			return
		}
		let pictures = media.filter { !$0.plays && $0.url != nil }
		let images = pictures.compactMap { item in item.url.map { ViewerImage(url: $0, label: item.label) } }
		viewing = ViewerRequest(images: images, start: pictures.firstIndex { $0.id == attachment.id } ?? 0)
	}

	@ViewBuilder
	private func pollBox(_ poll: PostDetail.PollResults) -> some View {
		if model.canVote, let open = model.status.displayed.poll {
			ballot(open, summary: poll.summary)
		} else {
			results(poll)
		}
	}

	/// The options to choose from, then Vote.
	private func ballot(_ poll: Poll, summary: String) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			ForEach(Array(poll.options.enumerated()), id: \.offset) { index, option in
				let isChosen = chosen.contains(index)
				Button {
					if poll.multiple {
						if isChosen { chosen.remove(index) } else { chosen.insert(index) }
					} else {
						chosen = [index]
					}
				} label: {
					HStack {
						Image(systemName: poll.multiple ? (isChosen ? "checkmark.square.fill" : "square") : (isChosen ? "largecircle.fill.circle" : "circle"))
							.foregroundStyle(Color.accentColor)
						Text(option.title)
							.foregroundStyle(.primary)
						Spacer(minLength: 0)
					}
					.frame(minHeight: 44)
					.contentShape(Rectangle())
				}
				.buttonStyle(.plain)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(option.title)
				.accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
			}
			Text(summary)
				.font(.footnote)
				.foregroundStyle(Color.subtle)
			Button(voting ? "Voting…" : "Vote") {
				vote()
			}
			.buttonStyle(.borderedProminent)
			.disabled(chosen.isEmpty || voting)
		}
		.padding(12)
		.background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
	}

	private func vote() {
		voting = true
		Task {
			let problem = await model.vote(chosen.sorted())
			voting = false
			if let problem {
				feedback?.failed()
				AccessibilityNotification.Announcement(problem).post()
			} else {
				chosen = []
				feedback?.done()
				// The ballot gives way to the results under the focus.
				AccessibilityNotification.Announcement("Voted.").post()
			}
		}
	}

	private func results(_ poll: PostDetail.PollResults) -> some View {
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
					actionToggle(.boost, in: interactions, title: "Boost", systemImage: "arrow.2.squarepath", onImage: "arrow.2.squarepath", tint: .boosted)
				}
				if let compose, model.status.quotePermission != .none {
					Button { compose(quoting: model.status) } label: {
						VStack(spacing: 4) {
							Image(systemName: "quote.bubble")
							Text("Quote")
						}
						.frame(maxWidth: .infinity, minHeight: 44)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.accessibilityElement(children: .ignore)
					.accessibilityLabel("Quote")
					.accessibilityAddTraits(.isButton)
				}
				actionToggle(.favourite, in: interactions, title: "Favourite", systemImage: "star", onImage: "star.fill", tint: .favourited)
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
			// Success shows in the button's own state, plus a tap; a refusal
			// turns it back without a word, so that's said.
			if interactions.isOn(interaction, for: status) != wasOn {
				feedback?.done()
			} else if let said {
				feedback?.failed()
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
