import ClientModel
import MastodonAPI
import SwiftUI

/// Notifications: mentions, boosts, favourites, follows. Each is one
/// VoiceOver element read with the notification template.
struct NotificationsView: View {
	let account: SignedInAccount
	let services: AppServices
	/// The tab's badge, counted again as notifications are read or arrive.
	let unread: UnreadNotifications
	@State private var timeline: NotificationTimeline
	private let client: MastodonClient

	init(account: SignedInAccount, services: AppServices, unread: UnreadNotifications) {
		self.account = account
		self.services = services
		self.unread = unread
		let client = account.client(transport: services.transport, userAgent: services.userAgent)
		self.client = client
		_timeline = State(initialValue: NotificationTimeline(source: .notifications(client)))
	}

	var body: some View {
		NotificationList(timeline: timeline, client: client)
			.onChange(of: timeline.savedPositions) { Task { await unread.refresh() } }
			.onChange(of: timeline.items.first?.id) { Task { await unread.refresh() } }
			.navigationTitle("Notifications")
			.tabToolbar()
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					NavigationLink {
						MessageRequestsView(client: client)
					} label: {
						Label("Message requests", systemImage: "tray")
					}
				}
			}
	}
}

/// Notifications, or only mentions, as a list.
struct NotificationList: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	let timeline: NotificationTimeline
	let client: MastodonClient

	var body: some View {
		TimelineList(timeline: timeline, client: client, emptyImage: "bell") { notification, navigate in
			let label = timeline.label(for: notification, templates: appearance?.templates ?? .default, settings: appearance?.text ?? .default)
			let summary = timeline.summary(for: notification, settings: appearance?.text ?? .default)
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
				NotificationRow(notification: notification, label: label, summary: summary, client: client, navigate: navigate)
			}
		}
	}
}

/// Notifications or mentions with their own model, opened from the
/// Timelines tab.
struct NotificationsScreen: View {
	let title: String
	let client: MastodonClient
	@State private var timeline: NotificationTimeline

	init(source: TimelineFeed<MastodonNotification>, title: String, client: MastodonClient) {
		self.title = title
		self.client = client
		_timeline = State(initialValue: NotificationTimeline(source: source))
	}

	var body: some View {
		NotificationList(timeline: timeline, client: client)
			.navigationTitle(title)
			.navigationBarTitleDisplayMode(.inline)
	}
}

/// A notification without a post, like a new follower: who it was and what
/// they did. Activating it opens their profile. A follow request can be
/// accepted or declined right here.
private struct NotificationRow: View {
	let notification: MastodonNotification
	let label: String
	let summary: NotificationSummary
	let client: MastodonClient
	let navigate: (Route) -> Void
	/// "Accepted" or "Declined", once answered.
	@State private var answer: String?
	@State private var answering = false
	@Environment(\.feedback) private var feedback
	@Environment(\.postCommand) private var postCommand
	private var isOpenRequest: Bool {
		notification.type == .followRequest && answer == nil
	}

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
				if let answer {
					Text(answer)
						.font(.subheadline.weight(.semibold))
				} else if notification.type == .followRequest {
					HStack(spacing: 12) {
						Button("Accept") { respond(accept: true) }
							.buttonStyle(.borderedProminent)
						Button("Decline") { respond(accept: false) }
							.buttonStyle(.bordered)
					}
					.disabled(answering)
					.padding(.top, 4)
				}
			}
		}
		.padding(.vertical, 6)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.onTapGesture { openProfile() }
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(label)
		.accessibilityValue(answer ?? "")
		.accessibilityIdentifier("notification")
		.accessibilityAction(.default) { openProfile() }
		// Listed in reverse: Accept, Decline, View profile.
		// Of the post shortcuts, only View profile means anything here.
		.onChange(of: postCommand) { _, command in
			guard let command else { return }
			if command.action == .viewProfile {
				openProfile()
			} else {
				feedback?.failed()
				AccessibilityNotification.Announcement("This notification has no post.").post()
			}
		}
		.accessibilityActions {
			Button("View profile") { openProfile() }
			if isOpenRequest {
				Button("Decline") { respond(accept: false) }
				Button("Accept") { respond(accept: true) }
			}
		}
	}

	private func respond(accept: Bool) {
		guard !answering else { return }
		answering = true
		let id = notification.account.id
		let name = summary.actorName
		Task {
			defer { answering = false }
			do {
				if accept {
					try await client.acceptFollowRequest(accountID: id)
				} else {
					try await client.declineFollowRequest(accountID: id)
				}
				answer = accept ? "Accepted" : "Declined"
				feedback?.done()
				AccessibilityNotification.LayoutChanged().post()
				AccessibilityNotification.Announcement(accept ? "\(name) can follow you now." : "Declined \(name)'s request.").post()
			} catch {
				let message = (error as? MastodonError)?.message ?? "Couldn't answer the request. Try again."
				feedback?.failed()
				AccessibilityNotification.Announcement(message).post()
			}
		}
	}

	private func openProfile() {
		navigate(.profile(.local(notification.account)))
	}
}
