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
	/// Unmute or Unblock on each row, which then leaves the list.
	private let undo: AccountAction?

	init(title: String, model: AccountListModel, client: MastodonClient, undo: AccountAction? = nil) {
		self.title = title
		_model = State(initialValue: model)
		self.client = client
		self.undo = undo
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
				.accessibilityActions {
					if let undo {
						Button(Self.undoTitle(undo)) { perform(undo, on: account) }
					}
				}
				.swipeActions {
					if let undo, !voiceOverEnabled {
						Button(Self.undoTitle(undo)) { perform(undo, on: account) }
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

extension AccountListView {
	static func undoTitle(_ action: AccountAction) -> String {
		switch action {
		case .unmute: "Unmute"
		case .unblock: "Unblock"
		case .unfollow: "Unfollow"
		case .mute: "Mute"
		case .block: "Block"
		}
	}

	private func perform(_ action: AccountAction, on account: Account) {
		Task {
			let name = AccountListModel.name(for: account, settings: .default)
			do {
				_ = try await client.perform(action, accountID: account.id)
				model.remove(account)
				feedback?.done()
				AccessibilityNotification.Announcement(action == .unblock ? "Unblocked \(name)." : "Unmuted \(name).").post()
			} catch {
				feedback?.failed()
				let reason = (error as? MastodonError)?.message ?? "Try again."
				AccessibilityNotification.Announcement("Couldn't change it. \(reason)").post()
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
