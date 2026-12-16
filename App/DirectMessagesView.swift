import ClientModel
import MastodonAPI
import SwiftUI

/// Private conversations, each shown as its newest post with "Unread" and
/// who else is in it above. Opening one marks it read.
struct DirectMessagesScreen: View {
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
				let notice = timeline.notice(for: conversation, settings: .default)
				StatusRow(
					status: status,
					label: timeline.label(for: conversation, templates: .default, settings: .default),
					summary: timeline.summary(for: status, settings: .default),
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
