import ClientModel
import MastodonAPI
import SwiftUI

/// The hashtags you follow, each with Unfollow, and a field to follow
/// another.
struct FollowedHashtagsView: View {
	let client: MastodonClient
	@State private var model: FollowedHashtags
	@State private var typed = ""
	@State private var route: Route?
	@Environment(\.feedback) private var feedback
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	init(client: MastodonClient) {
		self.client = client
		_model = State(initialValue: FollowedHashtags(client: client))
	}

	var body: some View {
		List {
			Section {
				TextField("Hashtag to follow", text: $typed)
					.autocorrectionDisabled()
					.textInputAutocapitalization(.never)
					.submitLabel(.done)
					.onSubmit(follow)
				Button("Follow", action: follow)
					.disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
			}
			Section {
				switch model.phase {
				case .loading:
					ProgressView()
				case .failed(let message):
					Text(message)
				case .loaded:
					if model.tags.isEmpty {
						Text("You don't follow any hashtags.")
					}
					ForEach(model.tags, id: \.name) { tag in
						Button("#\(tag.name)") {
							route = .timeline(.hashtag(tag.name))
						}
						.foregroundStyle(.primary)
						.accessibilityAction(named: "Unfollow") { unfollow(tag) }
						.swipeActions {
							if !voiceOverEnabled {
								Button("Unfollow", role: .destructive) { unfollow(tag) }
							}
						}
					}
				}
			}
		}
		.navigationTitle("Followed hashtags")
		.navigationBarTitleDisplayMode(.inline)
		.task { await model.load() }
		.routes($route, client: client)
	}

	private func follow() {
		let name = typed
		Task {
			let said = await model.follow(name)
			if !said.hasPrefix("Couldn't") {
				typed = ""
			}
			say(said)
		}
	}

	private func unfollow(_ tag: Tag) {
		Task { say(await model.unfollow(tag)) }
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
