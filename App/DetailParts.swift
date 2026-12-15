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
