import ClientModel
import MastodonAPI
import SwiftUI

/// One post on its own screen: the text by paragraph, then attachments, poll,
/// link preview, links, details and the thread. Each section starts with a
/// heading, so the rotor jumps between them.
struct PostDetailView: View {
	@State private var model: PostDetailModel
	@State private var revealed: Bool
	/// The screen opened from here: a profile, a list, another post.
	@State private var route: Route?
	private let client: MastodonClient

	@Environment(\.openURL) private var openURL

	init(status: Status, client: MastodonClient) {
		let model = PostDetailModel(status: status, client: client)
		_model = State(initialValue: model)
		_revealed = State(initialValue: !model.detail(settings: .default).startsHidden)
		self.client = client
	}

	var body: some View {
		let detail = model.detail(settings: .default)
		List {
			postSection(detail)
			if revealed {
				attachmentsSection(detail)
				pollSection(detail)
				cardSection(detail)
				linksSection(detail)
			}
			detailsSection(detail)
			threadSections
		}
		.navigationTitle("Post")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				ShareMenu(url: detail.url)
			}
		}
		.task {
			async let thread: Void = model.loadThread()
			await model.refresh()
			await thread
		}
		.routes($route, client: client)
	}

	// MARK: Sections

	private func postSection(_ detail: PostDetail) -> some View {
		Section {
			// The author's name opens their profile; it's also the heading
			// the rotor jumps to.
			Button {
				route = .profile(id: detail.authorAccount.id, account: detail.authorAccount)
			} label: {
				Text(detail.author)
					.font(.headline)
					.frame(maxWidth: .infinity, alignment: .leading)
			}
			.accessibilityAddTraits(.isHeader)
			if let booster = detail.booster, let account = detail.boosterAccount {
				OpenRow(booster) { route = .profile(id: account.id, account: account) }
			}
			if let replyTo = detail.replyTo {
				Text(replyTo)
			}
			if let warning = detail.contentWarning {
				// The value says whether the text is showing, and VoiceOver
				// speaks its change by itself.
				OpenRow("Content warning: \(warning)") { revealed.toggle() }
					.accessibilityValue(revealed ? "Text shown" : "Text hidden")
			}
			if revealed {
				ForEach(Array(detail.paragraphs.enumerated()), id: \.offset) { _, paragraph in
					Text(paragraph)
						.textSelection(.enabled)
				}
				if let quote = detail.quote {
					if let quoted = quote.status {
						OpenRow(quote.label) { route = .post(quoted) }
					} else {
						Text(quote.label)
					}
				}
			}
		}
	}

	@ViewBuilder
	private func attachmentsSection(_ detail: PostDetail) -> some View {
		if !detail.media.isEmpty {
			Section {
				SectionHeading(detail.media.count == 1 ? "Attachment" : "\(detail.media.count) attachments")
				ForEach(detail.media) { attachment in
					if let url = attachment.url {
						OpenRow(attachment.label) { openURL(url) }
					} else {
						Text(attachment.label)
					}
				}
			}
		}
	}

	@ViewBuilder
	private func pollSection(_ detail: PostDetail) -> some View {
		if let poll = detail.poll {
			Section {
				SectionHeading("Poll")
				ForEach(Array(poll.options.enumerated()), id: \.offset) { _, option in
					Text(option)
				}
				Text(poll.summary)
			}
		}
	}

	@ViewBuilder
	private func cardSection(_ detail: PostDetail) -> some View {
		if let card = detail.card {
			Section {
				SectionHeading("Link preview")
				Button {
					if let url = card.url { openURL(url) }
				} label: {
					VStack(alignment: .leading, spacing: 4) {
						Text(card.title).font(.headline)
						if !card.description.isEmpty {
							Text(card.description)
						}
					}
					.frame(maxWidth: .infinity, alignment: .leading)
				}
				.disabled(card.url == nil)
				.accessibilityElement(children: .combine)
				.accessibilityAddTraits(.isLink)
			}
		}
	}

	@ViewBuilder
	private func linksSection(_ detail: PostDetail) -> some View {
		if !detail.links.isEmpty {
			Section {
				SectionHeading(detail.links.count == 1 ? "Link" : "\(detail.links.count) links")
				LinkRows(links: detail.links, mentions: detail.mentions) { route = $0 }
			}
		}
	}

	/// When, who can see it, and the counts. Boosts and favourites open the
	/// list of who did it.
	private func detailsSection(_ detail: PostDetail) -> some View {
		Section {
			SectionHeading("Details")
			ForEach(detail.facts, id: \.self) { fact in
				Text(fact)
			}
			Text(detail.replies)
			reactionRow(detail.boosts, route: .boostedBy(statusID: model.status.displayed.id))
			reactionRow(detail.favourites, route: .favouritedBy(statusID: model.status.displayed.id))
			if let quotes = detail.quotes {
				Text(quotes)
			}
		}
	}

	@ViewBuilder
	private func reactionRow(_ reaction: PostDetail.Reaction, route target: Route) -> some View {
		if reaction.count > 0 {
			OpenRow(reaction.text) { route = target }
		} else {
			Text(reaction.text)
		}
	}

	@ViewBuilder
	private var threadSections: some View {
		if !model.ancestors.isEmpty {
			Section {
				SectionHeading("Earlier in the thread")
				threadRows(model.ancestors)
			}
		}
		switch model.threadPhase {
		case .loading:
			Section {
				ProgressView("Loading the thread…")
					.frame(maxWidth: .infinity)
			}
		case .failed(let message):
			Section {
				Text(message)
				Button("Try loading the thread again") {
					Task { await model.loadThread() }
				}
			}
		case .loaded:
			if !model.descendants.isEmpty {
				Section {
					SectionHeading(model.repliesHeading)
					threadRows(model.descendants)
				}
			}
		}
	}

	private func threadRows(_ statuses: [Status]) -> some View {
		ForEach(statuses, id: \.id) { status in
			StatusRow(status: status, label: model.label(for: status, templates: .default, settings: .default)) {
				route = $0
			}
		}
	}
}
