import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// One post: a single VoiceOver element whose label comes from the post
/// template, with everything else as named actions. Activating it opens the
/// post. It isn't a button, so VoiceOver doesn't add "button" to every post.
struct StatusRow: View {
	let status: Status
	let label: String
	let open: () -> Void

	@Environment(\.openURL) private var openURL
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
	@State private var showingLinks = false

	var body: some View {
		Text(label)
			.font(.body)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
			.onTapGesture(perform: open)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(label)
			.accessibilityAction(.default, open)
			// Named actions are the only VoiceOver path. They're listed in
			// reverse order of declaration, so this reads: Open links, Open in
			// browser, Copy link.
			.accessibilityActions {
				if let url = postURL {
					Button("Copy link") { copy(url) }
					Button("Open in browser") { openURL(url) }
				}
				if !links.isEmpty {
					Button("Open links") { showingLinks = true }
				}
			}
			// The same actions for touch, in reading order. Empty while
			// VoiceOver runs, or every action would be listed twice.
			.contextMenu {
				if !voiceOverEnabled {
					if !links.isEmpty {
						Button("Open links") { showingLinks = true }
					}
					if let url = postURL {
						Button("Open in browser") { openURL(url) }
						Button("Copy link") { copy(url) }
					}
				}
			}
			.confirmationDialog("Links", isPresented: $showingLinks) {
				ForEach(links.indices, id: \.self) { index in
					if let url = links[index].url {
						Button(links[index].title) { openURL(url) }
					}
				}
			}
	}

	/// The post's page on its own server.
	private var postURL: URL? {
		let shown = status.displayed
		return shown.url ?? URL(string: shown.uri)
	}

	private var links: [PostText.Link] {
		let shown = status.displayed
		return PostText(html: shown.content, mentions: shown.mentions).links.filter { $0.url != nil }
	}

	private func copy(_ url: URL) {
		UIPasteboard.general.url = url
		AccessibilityNotification.Announcement("Link copied.").post()
	}
}
