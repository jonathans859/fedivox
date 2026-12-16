import ClientModel
import MastodonAPI
import SwiftUI

/// Notifications your server held back, one row per person: their name,
/// how many, and the latest post. The row opens their profile; Accept
/// and Dismiss are actions on it. Below, whose notifications are held.
struct MessageRequestsView: View {
	let client: MastodonClient
	@State private var model: MessageRequests
	@State private var route: Route?
	@Environment(\.feedback) private var feedback
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	init(client: MastodonClient) {
		self.client = client
		_model = State(initialValue: MessageRequests(client: client))
	}

	var body: some View {
		List {
			Section {
				switch model.phase {
				case .loading:
					ProgressView("Loading requests…")
				case .failed(let message):
					Text(message)
					Button("Try again") {
						Task { await model.load() }
					}
				case .loaded:
					if model.requests.isEmpty {
						Text("No message requests.")
					}
					ForEach(model.requests) { request in
						row(request)
					}
				}
			}
			if let policy = model.policy {
				Section {
					Text("Notifications from")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					ForEach(NotificationPolicy.Group.allCases, id: \.self) { group in
						Picker(MessageRequests.name(group), selection: Binding(
							get: { policy[group] },
							set: { handling in
								Task {
									if let problem = await model.set(group, to: handling) {
										say(problem)
									}
								}
							}
						)) {
							ForEach(MessageRequests.handlings, id: \.self) { handling in
								Text(MessageRequests.name(handling)).tag(handling)
							}
						}
						.pickerStyle(.menu)
					}
				}
			}
		}
		.navigationTitle("Message requests")
		.navigationBarTitleDisplayMode(.inline)
		.task { await model.load() }
		.refreshable { await model.load() }
		.routes($route, client: client)
	}

	private func row(_ request: NotificationRequest) -> some View {
		Button {
			route = .profile(ProfileTarget(id: request.account.id, acct: request.account.acct, account: request.account))
		} label: {
			Text(MessageRequests.summary(of: request, settings: appearance?.text ?? .default) { PostText(html: $0.content, mentions: $0.mentions).text })
				.lineLimit(5)
				.foregroundStyle(.primary)
		}
		// Listed in reverse: Accept, then Dismiss.
		.accessibilityActions {
			Button("Dismiss") { act { await model.dismiss(request) } }
			Button("Accept") { act { await model.accept(request) } }
		}
		.swipeActions {
			if !voiceOverEnabled {
				Button("Dismiss", role: .destructive) { act { await model.dismiss(request) } }
				Button("Accept") { act { await model.accept(request) } }
					.tint(.accentColor)
			}
		}
	}

	private func act(_ action: @escaping @MainActor () async -> String) {
		Task { say(await action()) }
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
