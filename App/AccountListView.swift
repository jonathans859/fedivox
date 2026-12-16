import ClientModel
import MastodonAPI
import SwiftUI

/// A list of people, like who boosted or favourited a post. Each opens their
/// profile.
struct AccountListView: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	let title: String
	@State private var model: AccountListModel
	@State private var route: Route?
	@Environment(\.feedback) private var feedback
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
	private let client: MastodonClient
	/// Actions on each row, like Unmute or Accept; after one, the person
	/// leaves the list.
	private let actions: [PersonAction]

	init(title: String, model: AccountListModel, client: MastodonClient, actions: [PersonAction] = []) {
		self.title = title
		_model = State(initialValue: model)
		self.client = client
		self.actions = actions
	}

	var body: some View {
		content
			.navigationTitle(title)
			.navigationBarTitleDisplayMode(.inline)
			.task { await model.loadIfNeeded() }
			.routes($route, client: client)
	}

	@ViewBuilder
	private var content: some View {
		switch model.phase {
		case .initial, .loading:
			ProgressView("Loading…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load the list", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await model.loadIfNeeded() }
				}
			}
		case .loaded:
			if model.accounts.isEmpty {
				ContentUnavailableView("Nobody here", systemImage: "person.2", description: Text(model.emptyMessage))
			} else {
				list
			}
		}
	}

	private var list: some View {
		List {
			ForEach(model.accounts) { account in
				Button {
					route = .profile(model.target(for: account))
				} label: {
					PersonRow(
						account: account,
						name: AccountListModel.name(for: account, settings: appearance?.text ?? .default),
						handle: model.target(for: account).acct
					)
				}
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(model.label(for: account, settings: appearance?.text ?? .default))
				.accessibilityAddTraits(.isButton)
				// Declared in reverse: the rotor lists the last one first.
				.accessibilityActions {
					ForEach(actions.reversed(), id: \.name) { action in
						Button(action.name) { perform(action, on: account) }
					}
				}
				.swipeActions {
					if !voiceOverEnabled {
						ForEach(actions, id: \.name) { action in
							Button(action.name) { perform(action, on: account) }
						}
					}
				}
				.onAppear {
					if account.id == model.accounts.last?.id {
						Task { await model.loadMore() }
					}
				}
			}
			if model.isLoadingMore {
				ProgressView("Loading more…")
					.frame(maxWidth: .infinity)
			} else if let problem = model.moreProblem {
				Text(problem)
				Button("Try loading more again") {
					Task { await model.loadMore() }
				}
			} else if model.hasMore {
				Button("Load more") {
					Task { await model.loadMore() }
				}
			}
		}
	}
}

/// Something to do to a person in a list, which takes them off it.
struct PersonAction {
	let name: String
	/// What's said after, given their name: "Unmuted Alice."
	let done: (String) -> String
	let perform: @Sendable (Account) async throws -> Void

	static func unmute(_ client: MastodonClient) -> PersonAction {
		PersonAction(name: "Unmute", done: { "Unmuted \($0)." }) { _ = try await client.perform(.unmute, accountID: $0.id) }
	}

	static func unblock(_ client: MastodonClient) -> PersonAction {
		PersonAction(name: "Unblock", done: { "Unblocked \($0)." }) { _ = try await client.perform(.unblock, accountID: $0.id) }
	}

	static func accept(_ client: MastodonClient) -> PersonAction {
		PersonAction(name: "Accept", done: { "\($0) follows you now." }) { try await client.acceptFollowRequest(accountID: $0.id) }
	}

	static func decline(_ client: MastodonClient) -> PersonAction {
		PersonAction(name: "Decline", done: { "Declined \($0)." }) { try await client.declineFollowRequest(accountID: $0.id) }
	}
}

extension AccountListView {
	private func perform(_ action: PersonAction, on account: Account) {
		Task {
			let name = AccountListModel.name(for: account, settings: appearance?.text ?? .default)
			do {
				try await action.perform(account)
				model.remove(account)
				feedback?.done()
				AccessibilityNotification.Announcement(action.done(name)).post()
			} catch {
				feedback?.failed()
				let reason = (error as? MastodonError)?.message ?? "Try again."
				AccessibilityNotification.Announcement("Couldn't \(action.name.lowercased()) \(name). \(reason)").post()
			}
		}
	}
}

/// A person in a list: picture, name and handle.
struct PersonRow: View {
	let account: Account
	let name: String
	let handle: String

	var body: some View {
		HStack(spacing: 12) {
			Avatar(url: account.pictureURL, initial: name.first.map { String($0).uppercased() } ?? "?")
			VStack(alignment: .leading, spacing: 2) {
				Text(name)
					.font(.headline)
					.foregroundStyle(.primary)
				Text("@" + handle)
					.font(.subheadline)
					.foregroundStyle(Color.subtle)
			}
			Spacer(minLength: 0)
		}
		.contentShape(Rectangle())
	}
}
