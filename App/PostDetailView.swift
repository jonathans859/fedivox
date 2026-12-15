import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// One post on its own screen: the text by paragraph, then attachments, poll,
/// link preview, links, facts and the thread. Each section starts with a
/// heading, so the rotor jumps between them.
struct PostDetailView: View {
	@State private var model: PostDetailModel
	@State private var revealed: Bool
	/// A post from the thread or the quote, shown on its own screen.
	@State private var openedPost: Status?
	private let detail: PostDetail
	private let client: MastodonClient

	@Environment(\.openURL) private var openURL

	init(status: Status, client: MastodonClient) {
		let model = PostDetailModel(status: status, client: client)
		let detail = model.detail(settings: .default)
		_model = State(initialValue: model)
		_revealed = State(initialValue: !detail.startsHidden)
		self.detail = detail
		self.client = client
	}

	var body: some View {
		List {
			postSection
			if revealed {
				attachmentsSection
				pollSection
				cardSection
				linksSection
			}
			factsSection
			threadSections
		}
		.navigationTitle("Post")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if let url = detail.url {
				ToolbarItem(placement: .topBarTrailing) {
					Menu {
						Button("Open in browser") { openURL(url) }
						Button("Copy link") {
							UIPasteboard.general.url = url
							AccessibilityNotification.Announcement("Link copied.").post()
						}
					} label: {
						Label("More", systemImage: "ellipsis.circle")
					}
				}
			}
		}
		.task { await model.loadThread() }
		.navigationDestination(item: $openedPost) { status in
			PostDetailView(status: status, client: client)
		}
	}

	// MARK: Sections

	private var postSection: some View {
		Section {
			heading(detail.author)
			ForEach(detail.context, id: \.self) { line in
				Text(line)
			}
			if let warning = detail.contentWarning {
				// The value says whether the text is showing, and VoiceOver
				// speaks its change by itself.
				Button {
					revealed.toggle()
				} label: {
					Text("Content warning: \(warning)")
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				.accessibilityValue(revealed ? "Text shown" : "Text hidden")
			}
			if revealed {
				ForEach(Array(detail.paragraphs.enumerated()), id: \.offset) { _, paragraph in
					Text(paragraph)
						.textSelection(.enabled)
				}
				if let quote = detail.quote {
					if let quoted = quote.status {
						Button {
							openedPost = quoted
						} label: {
							Text(quote.label)
								.frame(maxWidth: .infinity, alignment: .leading)
						}
					} else {
						Text(quote.label)
					}
				}
			}
		}
	}

	@ViewBuilder
	private var attachmentsSection: some View {
		if !detail.media.isEmpty {
			Section {
				heading(detail.media.count == 1 ? "Attachment" : "\(detail.media.count) attachments")
				ForEach(detail.media) { attachment in
					if let url = attachment.url {
						Button(attachment.label) { openURL(url) }
					} else {
						Text(attachment.label)
					}
				}
			}
		}
	}

	@ViewBuilder
	private var pollSection: some View {
		if let poll = detail.poll {
			Section {
				heading("Poll")
				ForEach(Array(poll.options.enumerated()), id: \.offset) { _, option in
					Text(option)
				}
				Text(poll.summary)
			}
		}
	}

	@ViewBuilder
	private var cardSection: some View {
		if let card = detail.card {
			Section {
				heading("Link preview")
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

	/// Links, mentions and hashtags. They carry the link trait, so VoiceOver's
	/// Links rotor moves between them.
	@ViewBuilder
	private var linksSection: some View {
		if !detail.links.isEmpty {
			Section {
				heading(detail.links.count == 1 ? "Link" : "\(detail.links.count) links")
				ForEach(Array(detail.links.enumerated()), id: \.offset) { _, link in
					if let url = link.url {
						Button(link.title) { openURL(url) }
							.accessibilityAddTraits(.isLink)
							.accessibilityRemoveTraits(.isButton)
					}
				}
			}
		}
	}

	private var factsSection: some View {
		Section {
			heading("Details")
			ForEach(detail.facts, id: \.self) { fact in
				Text(fact)
			}
		}
	}

	@ViewBuilder
	private var threadSections: some View {
		if !model.ancestors.isEmpty {
			Section {
				heading("Earlier in the thread")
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
					heading(model.descendants.count == 1 ? "1 reply" : "\(model.descendants.count) replies")
					threadRows(model.descendants)
				}
			}
		}
	}

	private func threadRows(_ statuses: [Status]) -> some View {
		ForEach(statuses, id: \.id) { status in
			StatusRow(status: status, label: model.label(for: status, templates: .default, settings: .default)) {
				openedPost = status
			}
		}
	}

	/// A section title as the section's first row: the rotor's Headings reach
	/// it, and it keeps full contrast, which grouped-list headers don't.
	private func heading(_ text: String) -> some View {
		Text(text)
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
	}
}
