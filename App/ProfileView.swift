import ClientModel
import MastodonAPI
import SwiftUI

/// Someone's profile: name, handle, bio, fields, counts, then their posts.
struct ProfileView: View {
	@State private var model: ProfileModel
	/// The screen opened from here: a post, another profile.
	@State private var route: Route?
	private let client: MastodonClient

	init(accountID: String, account: Account?, client: MastodonClient) {
		_model = State(initialValue: ProfileModel(accountID: accountID, account: account, client: client))
		self.client = client
	}

	var body: some View {
		content
			.navigationTitle("Profile")
			.navigationBarTitleDisplayMode(.inline)
			.task { await model.load() }
			.routes($route, client: client)
	}

	@ViewBuilder
	private var content: some View {
		switch model.phase {
		case .loading:
			ProgressView("Loading the profile…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load the profile", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await model.load() }
				}
			}
		case .loaded:
			if let account = model.account {
				profile(ProfileDetail(account: account, server: client.instance.host(), in: TextEnvironment()))
			}
		}
	}

	private func profile(_ detail: ProfileDetail) -> some View {
		List {
			Section {
				SectionHeading(detail.name)
				Text(detail.handle)
					.textSelection(.enabled)
				ForEach(detail.notes, id: \.self) { Text($0) }
				ForEach(Array(detail.bio.enumerated()), id: \.offset) { _, paragraph in
					Text(paragraph)
						.textSelection(.enabled)
				}
				ForEach(Array(detail.fields.enumerated()), id: \.offset) { _, field in
					Text(field)
				}
				Text(detail.counts)
				Text(detail.dates)
			}
			if !detail.links.isEmpty {
				Section {
					SectionHeading(detail.links.count == 1 ? "Link" : "\(detail.links.count) links")
					LinkRows(links: detail.links) { route = $0 }
				}
			}
			postsSection
		}
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				ShareMenu(url: detail.url)
			}
		}
	}

	@ViewBuilder
	private var postsSection: some View {
		let posts = model.posts
		Section {
			SectionHeading("Posts")
			switch posts.phase {
			case .initial, .loading:
				ProgressView("Loading posts…")
					.frame(maxWidth: .infinity)
			case .failed(let message):
				Text(message)
				Button("Try loading posts again") {
					Task { await posts.loadIfNeeded() }
				}
			case .loaded:
				if posts.statuses.isEmpty {
					Text("No posts.")
				}
				ForEach(posts.statuses, id: \.id) { status in
					StatusRow(status: status, label: posts.label(for: status, templates: .default, settings: .default)) {
						route = $0
					}
					.onAppear {
						if status.id == posts.statuses.last?.id {
							Task { await posts.loadOlder() }
						}
					}
				}
				if posts.isLoadingOlder {
					ProgressView("Loading older posts…")
						.frame(maxWidth: .infinity)
				} else if let problem = posts.olderProblem {
					Text(problem)
					Button("Try loading older posts again") {
						Task { await posts.loadOlder() }
					}
				} else if posts.hasOlder {
					Button("Load older posts") {
						Task { await posts.loadOlder() }
					}
				}
			}
		}
	}
}
