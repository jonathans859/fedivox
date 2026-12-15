import ClientModel
import MastodonAPI
import SwiftUI

/// Notifications: mentions, boosts, favourites, follows. Each is one
/// VoiceOver element read with the notification template.
struct NotificationsView: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var timeline: NotificationTimeline
	private let client: MastodonClient

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		let client = account.client(transport: services.transport, userAgent: services.userAgent)
		self.client = client
		_timeline = State(initialValue: NotificationTimeline(source: .notifications(client)))
	}

	var body: some View {
		TimelineList(timeline: timeline, client: client, isOnline: services.isOnline, emptyImage: "bell") { notification, navigate in
			let label = timeline.label(for: notification, templates: .default, settings: .default)
			let summary = timeline.summary(for: notification, settings: .default)
			if let status = notification.status, let post = summary.post {
				// About a post: the post's row, with who did what above it,
				// and their profile first among the people.
				StatusRow(
					status: status,
					label: label,
					summary: post,
					notice: StatusRow.Notice(line: summary.line, systemImage: summary.systemImage, time: summary.time),
					notification: notification,
					navigate: navigate
				)
			} else {
				NotificationRow(notification: notification, label: label, summary: summary, navigate: navigate)
			}
		}
		.navigationTitle("Notifications")
		.accountToolbar(account, services: services)
	}
}

/// A notification without a post, like a new follower: who it was and what
/// they did. Activating it opens their profile.
private struct NotificationRow: View {
	let notification: MastodonNotification
	let label: String
	let summary: NotificationSummary
	let navigate: (Route) -> Void

	var body: some View {
		HStack(alignment: .top, spacing: 12) {
			Avatar(url: summary.picture, initial: summary.initial)
			VStack(alignment: .leading, spacing: 4) {
				Label(summary.line, systemImage: summary.systemImage)
					.font(.body)
					.fixedSize(horizontal: false, vertical: true)
				Text(summary.time)
					.font(.subheadline)
					.foregroundStyle(Color.subtle)
			}
		}
		.padding(.vertical, 6)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.onTapGesture { openProfile() }
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(label)
		.accessibilityIdentifier("notification")
		.accessibilityAction(.default) { openProfile() }
		.accessibilityAction(named: "View profile") { openProfile() }
	}

	private func openProfile() {
		navigate(.profile(.local(notification.account)))
	}
}
