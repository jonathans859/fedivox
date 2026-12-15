import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// A section title as the section's first row: the rotor's Headings reach it,
/// and it keeps full contrast, which grouped-list headers don't.
struct SectionHeading: View {
	let text: String

	init(_ text: String) {
		self.text = text
	}

	var body: some View {
		Text(text)
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
	}
}

/// A row that opens something: a full-width button with its text leading.
struct OpenRow: View {
	let text: String
	let action: () -> Void

	init(_ text: String, action: @escaping () -> Void) {
		self.text = text
		self.action = action
	}

	var body: some View {
		Button(action: action) {
			Text(text)
				.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}

/// Links, mentions and hashtags from a text. Mentions of known people open
/// their profile; everything else opens in the browser for now. They carry
/// the link trait, so VoiceOver's Links rotor moves between them.
struct LinkRows: View {
	let links: [PostText.Link]
	/// Who the text mentions, to open a mention's profile.
	var mentions: [Mention] = []
	let navigate: (Route) -> Void

	@Environment(\.openURL) private var openURL

	var body: some View {
		ForEach(Array(links.enumerated()), id: \.offset) { _, link in
			Button(link.title) { open(link) }
				.accessibilityAddTraits(.isLink)
				.accessibilityRemoveTraits(.isButton)
		}
	}

	private func open(_ link: PostText.Link) {
		if case .mention(let acct?) = link.kind, let mention = mentions.first(where: { $0.acct == acct }) {
			navigate(.profile(id: mention.id, account: nil))
		} else if let url = link.url {
			openURL(url)
		}
	}
}

/// Open in browser and Copy link, for a post or a profile, in the toolbar.
struct ShareMenu: View {
	let url: URL?

	@Environment(\.openURL) private var openURL

	var body: some View {
		if let url {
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
