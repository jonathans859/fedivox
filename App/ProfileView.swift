import ClientModel
import MastodonAPI
import SwiftUI

/// Someone's profile, drawn like any client: header image and picture, name,
/// handle, bio with its links in place, fields (a link is a link), counts,
/// featured hashtags, then their posts.
struct ProfileView: View {
	@State private var model: ProfileModel
	/// The screen opened from here: a post, another profile.
	@State private var route: Route?
	private let client: MastodonClient

	@Environment(\.openURL) private var openURL

	init(target: ProfileTarget, client: MastodonClient) {
		_model = State(initialValue: ProfileModel(target: target, client: client))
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
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 0) {
				banner(detail)
				VStack(alignment: .leading, spacing: 12) {
					names(detail)
					ForEach(detail.notes, id: \.self) { note in
						Label(note, systemImage: "info.circle")
							.font(.subheadline)
					}
					ForEach(Array(detail.bio.enumerated()), id: \.offset) { _, paragraph in
						LinkedText(text: paragraph) { route = $0 }
					}
					fields(detail.fields)
					counts(detail)
					dates(detail)
				}
				.padding(.horizontal)
				.padding(.bottom)
				featuredTags
				postsSection
			}
		}
		.toolbar {
			ToolbarItem(placement: .topBarTrailing) {
				ShareMenu(url: detail.url)
			}
		}
	}

	/// The header image with the picture over its lower edge. Decorative.
	private func banner(_ detail: ProfileDetail) -> some View {
		ZStack(alignment: .bottomLeading) {
			Group {
				if let header = detail.header {
					AsyncImage(url: header) { phase in
						if let image = phase.image {
							image.resizable().scaledToFill()
						} else {
							Color.accentColor.opacity(0.15)
						}
					}
				} else {
					Color.accentColor.opacity(0.15)
				}
			}
			.frame(height: 130)
			.frame(maxWidth: .infinity)
			.clipped()
			.padding(.bottom, 40)
			Avatar(url: detail.picture, initial: detail.initial, size: 84)
				.overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 4))
				.padding(.leading)
		}
		.accessibilityHidden(true)
	}

	private func names(_ detail: ProfileDetail) -> some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(detail.name)
				.font(.title2.weight(.bold))
			Text("@" + detail.handle)
				.font(.subheadline)
				.foregroundStyle(Color.subtle)
		}
		// One heading with both: "Alice, @alice@example.social".
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
		.accessibilityIdentifier("profileName")
	}

	/// Each field is one row: a value that's a link opens it.
	@ViewBuilder
	private func fields(_ fields: [ProfileDetail.Field]) -> some View {
		if !fields.isEmpty {
			VStack(alignment: .leading, spacing: 0) {
				ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
					if index > 0 {
						Divider()
					}
					fieldRow(field)
				}
			}
			.padding(.horizontal, 12)
			.background(RoundedRectangle(cornerRadius: 10).fill(Color(uiColor: .secondarySystemBackground)))
		}
	}

	@ViewBuilder
	private func fieldRow(_ field: ProfileDetail.Field) -> some View {
		let row = VStack(alignment: .leading, spacing: 2) {
			Text(field.name)
				.font(.footnote.weight(.medium))
				.foregroundStyle(Color.subtle)
			HStack(spacing: 4) {
				Text(field.value)
					.foregroundStyle(field.url == nil ? Color.primary : Color.accentColor)
				if field.verified {
					Image(systemName: "checkmark.seal.fill")
						.foregroundStyle(.green)
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.vertical, 10)
		.contentShape(Rectangle())
		if let url = field.url {
			Button { openURL(url) } label: { row }
				.buttonStyle(.plain)
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(field.spoken)
				.accessibilityAddTraits(.isLink)
		} else {
			row
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(field.spoken)
		}
	}

	private func counts(_ detail: ProfileDetail) -> some View {
		HStack(spacing: 20) {
			count(detail.posts, "Posts", "post", "posts")
			count(detail.following, "Following", "following", "following")
			count(detail.followers, "Followers", "follower", "followers")
		}
	}

	private func count(_ value: Int, _ title: String, _ singular: String, _ plural: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 4) {
			Text(value.formatted()).font(.headline)
			Text(title).font(.subheadline).foregroundStyle(Color.subtle)
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("\(value.formatted()) \(value == 1 ? singular : plural)")
	}

	private func dates(_ detail: ProfileDetail) -> some View {
		Text([detail.joined, detail.lastPost].compactMap { $0 }.joined(separator: " "))
			.font(.footnote)
			.foregroundStyle(Color.subtle)
	}

	/// The hashtags they feature, each opening the hashtag's page.
	@ViewBuilder
	private var featuredTags: some View {
		if !model.featuredTags.isEmpty {
			VStack(alignment: .leading, spacing: 8) {
				SectionHeading("Featured hashtags")
					.padding(.horizontal)
				ScrollView(.horizontal) {
					HStack(spacing: 8) {
						ForEach(model.featuredTags) { tag in
							Button {
								if let url = tag.url { openURL(url) }
							} label: {
								Text("#" + tag.name)
									.font(.subheadline.weight(.medium))
									.padding(.horizontal, 12)
									.padding(.vertical, 8)
									.background(Capsule().fill(Color(uiColor: .secondarySystemBackground)))
							}
							.buttonStyle(.plain)
							.accessibilityLabel("#\(tag.name), \(tag.statusesCount.formatted()) \(tag.statusesCount == 1 ? "post" : "posts")")
							.accessibilityAddTraits(.isLink)
							.accessibilityRemoveTraits(.isButton)
						}
					}
					.padding(.horizontal)
				}
				.scrollIndicators(.hidden)
			}
			.padding(.bottom)
		}
	}

	@ViewBuilder
	private var postsSection: some View {
		Divider()
		SectionHeading("Posts")
			.padding(.horizontal)
			.padding(.top, 16)
			.padding(.bottom, 4)
		if let problem = model.postsProblem {
			VStack(alignment: .leading, spacing: 8) {
				Text(problem)
				Button("Try again") {
					Task { await model.load() }
				}
			}
			.padding()
		} else if let posts = model.posts {
			PostsList(posts: posts) { route = $0 }
		} else {
			ProgressView("Loading posts…")
				.frame(maxWidth: .infinity)
				.padding()
		}
	}
}

/// Someone's posts, page by page.
private struct PostsList: View {
	let posts: TimelineModel
	let navigate: (Route) -> Void
	@AccessibilityFocusState private var focusedPost: String?

	var body: some View {
		switch posts.phase {
		case .initial, .loading:
			ProgressView("Loading posts…")
				.frame(maxWidth: .infinity)
				.padding()
		case .failed(let message):
			VStack(alignment: .leading, spacing: 8) {
				Text(message)
				Button("Try loading posts again") {
					Task { await posts.loadIfNeeded() }
				}
			}
			.padding()
		case .loaded:
			if posts.statuses.isEmpty {
				Text("No posts yet.")
					.padding()
			}
			ForEach(posts.statuses, id: \.id) { status in
				StatusRow(
					status: status,
					label: posts.label(for: status, templates: .default, settings: .default),
					summary: posts.summary(for: status, settings: .default),
					navigate: navigate
				)
				.accessibilityFocused($focusedPost, equals: status.id)
				.environment(\.refocusPost, .toggling { focusedPost = $0 })
				.padding(.horizontal)
				.onAppear {
					if status.id == posts.statuses.last?.id {
						Task { await posts.loadOlder() }
					}
				}
				Divider()
			}
			footer
		}
	}

	@ViewBuilder
	private var footer: some View {
		if posts.isLoadingOlder {
			ProgressView("Loading older posts…")
				.frame(maxWidth: .infinity)
				.padding()
		} else if let problem = posts.olderProblem {
			VStack(alignment: .leading, spacing: 8) {
				Text(problem)
				Button("Try loading older posts again") {
					Task { await posts.loadOlder() }
				}
			}
			.padding()
		} else if posts.hasOlder {
			Button("Load older posts") {
				Task { await posts.loadOlder() }
			}
			.frame(maxWidth: .infinity)
			.padding()
		}
	}
}
