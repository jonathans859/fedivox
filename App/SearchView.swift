import ClientModel
import MastodonAPI
import SwiftUI

/// Search for people, hashtags and posts. It runs when the search is
/// submitted, then says what it found. A full handle or a post's address
/// finds them on their own server too.
struct SearchView: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	@State private var model: SearchModel
	@State private var route: Route?
	@AccessibilityFocusState private var focusedPost: String?
	@State private var command: PostCommand?
	private let client: MastodonClient

	init(client: MastodonClient) {
		_model = State(initialValue: SearchModel(client: client))
		self.client = client
	}

	var body: some View {
		List {
			results
		}
		.listStyle(.plain)
		.scrollBarHiddenFromVoiceOver()
		.background {
			// Only on a post, so typing in the search field keeps its keys.
			ShortcutButtons(actions: ShortcutAction.postActions) { action in
				command = PostCommand.next(action, target: focusedPost, after: command)
			}
			.disabled(focusedPost == nil)
		}
		.navigationTitle("Search")
		.navigationBarTitleDisplayMode(.inline)
		.searchable(text: $model.query, prompt: "People, hashtags and posts")
		.searchScopes($model.scope) {
			ForEach(SearchScope.allCases, id: \.self) { scope in
				Text(scope.name).tag(scope)
			}
		}
		.onSubmit(of: .search) { Task { await run() } }
		.onChange(of: model.scope) {
			if model.searched != nil {
				Task { await run() }
			}
		}
		.routes($route, client: client)
	}

	@ViewBuilder
	private var results: some View {
		switch model.phase {
		case .idle:
			EmptyView()
		case .loading:
			ProgressView("Searching…")
				.frame(maxWidth: .infinity)
		case .failed(let message):
			Text(message)
			Button("Try again") {
				Task { await run() }
			}
		case .loaded:
			if model.isEmpty {
				ContentUnavailableView.search(text: model.searched ?? "")
			}
			people
			hashtags
			posts
			more
		}
	}

	@ViewBuilder
	private var people: some View {
		if !model.accounts.isEmpty {
			Section {
				heading("People")
				ForEach(model.accounts) { account in
					Button {
						route = .profile(.local(account))
					} label: {
						PersonRow(
							account: account,
							name: AccountListModel.name(for: account, settings: appearance?.text ?? .default),
							handle: account.acct
						)
					}
					.accessibilityElement(children: .ignore)
					.accessibilityLabel(model.label(for: account, settings: appearance?.text ?? .default))
					.accessibilityAddTraits(.isButton)
					.onAppear { loadMoreIfLast(account.id, in: model.accounts.map(\.id)) }
				}
			}
		}
	}

	@ViewBuilder
	private var hashtags: some View {
		if !model.hashtags.isEmpty {
			Section {
				heading("Hashtags")
				ForEach(model.hashtags, id: \.name) { tag in
					Button {
						route = .timeline(.hashtag(tag.name))
					} label: {
						Label("#\(tag.name)", systemImage: "number")
							.foregroundStyle(.primary)
					}
					.onAppear { loadMoreIfLast(tag.name, in: model.hashtags.map(\.name)) }
				}
			}
		}
	}

	@ViewBuilder
	private var posts: some View {
		if !model.statuses.isEmpty {
			Section {
				heading("Posts")
				ForEach(model.statuses, id: \.id) { status in
					StatusRow(
						status: status,
						label: model.label(for: status, templates: appearance?.templates ?? .default, settings: appearance?.text ?? .default),
						summary: model.summary(for: status, settings: appearance?.text ?? .default),
						navigate: { route = $0 }
					)
					.accessibilityFocused($focusedPost, equals: status.id)
					.environment(\.postCommand, command?.target == status.id ? command : nil)
					.onAppear { loadMoreIfLast(status.id, in: model.statuses.map(\.id)) }
				}
			}
		}
	}

	@ViewBuilder
	private var more: some View {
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

	/// A first-row heading, which the headings rotor reaches.
	private func heading(_ text: String) -> some View {
		Text(text)
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
	}

	private func loadMoreIfLast(_ id: String, in ids: [String]) {
		if id == ids.last {
			Task { await model.loadMore() }
		}
	}

	/// Searches, then says what was found: focus stays in the search field.
	private func run() async {
		await model.search()
		switch model.phase {
		case .loaded:
			AccessibilityNotification.Announcement(model.summary).post()
		case .failed(let message):
			AccessibilityNotification.Announcement(message).post()
		case .idle, .loading:
			break
		}
	}
}
