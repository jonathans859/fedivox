import ClientModel
import MastodonAPI
import SwiftUI

/// Posts waiting to go out, soonest first. Each row reads the post and
/// when it goes; Reschedule and Cancel are actions on it.
struct ScheduledPostsView: View {
	@State private var posts: ScheduledPosts
	@State private var rescheduling: ScheduledStatus?
	@State private var cancelling: ScheduledStatus?
	@Environment(\.feedback) private var feedback
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	init(client: MastodonClient) {
		_posts = State(initialValue: ScheduledPosts(client: client))
	}

	var body: some View {
		content
			.navigationTitle("Scheduled posts")
			.navigationBarTitleDisplayMode(.inline)
			.task { await posts.load() }
			.refreshable { await posts.load() }
			.sheet(item: $rescheduling) { post in
				RescheduleView(post: post) { date in
					say(await posts.reschedule(post, to: date))
				}
			}
			.confirmationDialog("Cancel this post?", isPresented: Binding(
				get: { cancelling != nil },
				set: { if !$0 { cancelling = nil } }
			), titleVisibility: .visible) {
				Button("Cancel post", role: .destructive) {
					if let post = cancelling {
						Task { say(await posts.cancel(post)) }
					}
				}
				Button("Keep it", role: .cancel) {}
			}
	}

	@ViewBuilder
	private var content: some View {
		switch posts.phase {
		case .loading:
			ProgressView("Loading scheduled posts…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load scheduled posts", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await posts.load() }
				}
			}
		case .loaded:
			if posts.posts.isEmpty {
				ContentUnavailableView("No scheduled posts", systemImage: "calendar.badge.clock", description: Text("Turn on Post later when writing a post."))
			} else {
				List(posts.posts) { post in
					Button {
						rescheduling = post
					} label: {
						VStack(alignment: .leading, spacing: 4) {
							Text(ScheduledPosts.title(of: post))
								.lineLimit(4)
							Text(ScheduledPosts.when(post))
								.font(.subheadline)
						}
						.foregroundStyle(.primary)
					}
					.accessibilityElement(children: .combine)
					// Listed in reverse: Reschedule, then Cancel post.
					.accessibilityActions {
						Button("Cancel post") { cancelling = post }
						Button("Reschedule") { rescheduling = post }
					}
					.swipeActions {
						if !voiceOverEnabled {
							Button("Cancel post", role: .destructive) { cancelling = post }
						}
					}
				}
			}
		}
	}

	private func say(_ message: String) {
		if message.hasPrefix("Couldn't") {
			feedback?.failed()
		} else {
			feedback?.done()
		}
		AccessibilityNotification.Announcement(message).post()
	}
}

/// Picks a new time for a scheduled post.
private struct RescheduleView: View {
	let post: ScheduledStatus
	let save: (Date) async -> Void
	@State private var date: Date
	@Environment(\.dismiss) private var dismiss

	init(post: ScheduledStatus, save: @escaping (Date) async -> Void) {
		self.post = post
		self.save = save
		_date = State(initialValue: post.scheduledAt)
	}

	var body: some View {
		NavigationStack {
			Form {
				Text(ScheduledPosts.title(of: post))
					.lineLimit(6)
				DatePicker("Post at", selection: $date, in: Date().addingTimeInterval(ComposeModel.minimumScheduleDelay + 60)...)
			}
			.navigationTitle("Reschedule")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Save") {
						Task {
							await save(date)
							dismiss()
						}
					}
				}
			}
		}
	}
}
