import ClientModel
import MastodonAPI
import SwiftUI

/// Private conversations, each shown as its newest post with "Unread" and
/// who else is in it above. Opening one marks it read.
struct DirectMessagesScreen: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	let title: String
	let client: MastodonClient
	@State private var timeline: ConversationTimeline

	init(title: String, client: MastodonClient) {
		self.title = title
		self.client = client
		_timeline = State(initialValue: ConversationTimeline(source: .directMessages(client)))
	}

	var body: some View {
		TimelineList(timeline: timeline, client: client, emptyImage: "envelope") { conversation, navigate in
			if let status = conversation.lastStatus {
				let notice = timeline.notice(for: conversation, settings: appearance?.text ?? .default)
				StatusRow(
					status: status,
					label: timeline.label(for: conversation, templates: appearance?.templates ?? .default, settings: appearance?.labelSettings ?? .default),
					summary: timeline.summary(for: status, settings: appearance?.text ?? .default),
					notice: notice.isEmpty ? nil : StatusRow.Notice(line: notice, systemImage: "envelope", time: ""),
					navigate: { route in
						Task { await timeline.markRead(conversation, client: client) }
						navigate(route)
					}
				)
			}
		}
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
	}
}
