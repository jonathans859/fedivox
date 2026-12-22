import ClientModel
import MastodonAPI
import SwiftUI

/// Someone's profile, drawn like any client: header image and picture, name,
/// handle, bio with its links in place, fields (a link is a link), counts,
/// featured hashtags, then their posts.
struct ProfileView: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	@State private var model: ProfileModel
	/// The screen opened from here: a post, another profile.
	@State private var route: Route?
	@State private var editing = false
	/// The header or profile picture, full screen.
	@State private var viewing: ViewerRequest?
	/// How you and they are connected; nil on your own profile.
	@State private var relationship: RelationshipModel?
	@State private var confirmingBlock = false
	/// The post VoiceOver is on, and the latest shortcut for it.
	@AccessibilityFocusState private var focusedPost: String?
	@State private var command: PostCommand?
	private let client: MastodonClient
	@Environment(\.signedInAccountID) private var signedInAccountID

	@Environment(\.openURL) private var openURL

	init(target: ProfileTarget, client: MastodonClient) {
		_model = State(initialValue: ProfileModel(target: target, client: client))
		self.client = client
	}

	var body: some View {
		content
			.navigationTitle("Profile")
			.navigationBarTitleDisplayMode(.inline)
			// The header picture shows through a clear bar and the title
			// failed the contrast audit over it.
			.toolbarBackground(.visible, for: .navigationBar)
			.task { await model.load() }
			.task(id: model.freshAccountID) { await loadRelationship() }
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
				profile(ProfileDetail(account: account, server: client.instance.host(), in: TextEnvironment()), account: account)
			}
		}
	}

	private func profile(_ detail: ProfileDetail, account: Account) -> some View {
		ScrollView {
			LazyVStack(alignment: .leading, spacing: 0) {
				banner(detail)
				VStack(alignment: .leading, spacing: 12) {
					names(detail)
					if let relationship {
						RelationshipControls(model: relationship, account: account, client: client, confirmingBlock: $confirmingBlock)
					}
					ForEach(detail.notes, id: \.self) { note in
						Label(note, systemImage: "info.circle")
							.font(.subheadline)
					}
					ForEach(Array(detail.bio.enumerated()), id: \.offset) { _, paragraph in
						LinkedText(text: paragraph) { route = $0 }
					}
					fields(detail.fields)
					counts(detail, account: account)
					dates(detail)
				}
				.padding(.horizontal)
				.padding(.bottom)
				featuredTags
				postsSection
			}
		}
		.scrollBarHiddenFromVoiceOver()
		.background {
			ShortcutButtons(actions: ShortcutAction.postActions) { action in
				command = PostCommand.next(action, target: focusedPost, after: command)
			}
		}
		.toolbar {
			if account.id == signedInAccountID {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						editing = true
					} label: {
						Label("Edit profile", systemImage: "pencil")
					}
				}
			}
			// Declared last, so it's the item in the corner.
			ToolbarItem(placement: .topBarTrailing) {
				ShareMenu(url: detail.url)
			}
		}
		.fullScreenCover(item: $viewing) { ImageViewer(request: $0) }
		.sheet(isPresented: $editing) {
			ProfileEditView(editor: ProfileEditor(client: client)) { model.show($0) }
		}
	}

	/// The header image with the picture over its lower edge. Each opens
	/// full screen, and VoiceOver reads each by its owner's description.
	private func banner(_ detail: ProfileDetail) -> some View {
		ZStack(alignment: .bottomLeading) {
			Group {
				if let header = detail.header {
					Button {
						viewing = ViewerRequest(images: [ViewerImage(url: header, label: detail.headerLabel)])
					} label: {
						AsyncImage(url: header) { phase in
							if let image = phase.image {
								image.resizable().scaledToFill()
							} else {
								Color.accentColor.opacity(0.15)
							}
						}
						.frame(height: 130)
						.frame(maxWidth: .infinity)
						.clipped()
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.accessibilityLabel(detail.headerLabel)
					.accessibilityAddTraits(.isImage)
				} else {
					Color.accentColor.opacity(0.15)
						.frame(height: 130)
						.frame(maxWidth: .infinity)
						.accessibilityHidden(true)
				}
			}
			.padding(.bottom, 40)
			if let picture = detail.picture {
				Button {
					viewing = ViewerRequest(images: [ViewerImage(url: picture, label: detail.pictureLabel)])
				} label: {
					avatar(detail)
				}
				.buttonStyle(.plain)
				.padding(.leading)
				.accessibilityLabel(detail.pictureLabel)
				.accessibilityAddTraits(.isImage)
			} else {
				avatar(detail)
					.padding(.leading)
					.accessibilityHidden(true)
			}
		}
	}

	private func avatar(_ detail: ProfileDetail) -> some View {
		Avatar(url: detail.picture, initial: detail.initial, size: 84)
			.overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 4))
			.contentShape(Circle())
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

	private func loadRelationship() async {
		guard let id = model.freshAccountID, id != signedInAccountID, let account = model.account else {
			relationship = nil
			return
		}
		let loaded = RelationshipModel(account: account, settings: appearance?.text ?? .default, client: client)
		await loaded.load()
		relationship = loaded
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
						.foregroundStyle(Color.boosted)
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

	/// Following and followers open who they are.
	private func counts(_ detail: ProfileDetail, account: Account) -> some View {
		HStack(spacing: 20) {
			count(detail.posts, "Posts", "post", "posts")
				.accessibilityElement(children: .ignore)
				.accessibilityLabel(spokenCount(detail.posts, "post", "posts"))
			Button {
				route = .following(account)
			} label: {
				count(detail.following, "Following", "following", "following")
			}
			.buttonStyle(.plain)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(spokenCount(detail.following, "following", "following"))
			.accessibilityAddTraits(.isButton)
			Button {
				route = .followers(account)
			} label: {
				count(detail.followers, "Followers", "follower", "followers")
			}
			.buttonStyle(.plain)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(spokenCount(detail.followers, "follower", "followers"))
			.accessibilityAddTraits(.isButton)
		}
	}

	private func count(_ value: Int, _ title: String, _ singular: String, _ plural: String) -> some View {
		HStack(alignment: .firstTextBaseline, spacing: 4) {
			Text(value.formatted()).font(.headline).foregroundStyle(.primary)
			Text(title).font(.subheadline).foregroundStyle(Color.subtle)
		}
		.contentShape(Rectangle())
	}

	private func spokenCount(_ value: Int, _ singular: String, _ plural: String) -> String {
		"\(value.formatted()) \(value == 1 ? singular : plural)"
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

	/// Which posts are listed, as chips to switch on and off. Each is a
	/// toggle, so VoiceOver says whether it's on.
	private var filters: some View {
		ScrollView(.horizontal) {
			HStack(spacing: 8) {
				chip("Replies", isOn: model.filter.replies) { $0.replies.toggle() }
				chip("Boosts", isOn: model.filter.boosts) { $0.boosts.toggle() }
				chip("With media", isOn: model.filter.media == .with) { $0.media = $0.media == .with ? .any : .with }
				chip("Without media", isOn: model.filter.media == .without) { $0.media = $0.media == .without ? .any : .without }
			}
			.padding(.horizontal)
			.padding(.vertical, 8)
		}
		.scrollIndicators(.hidden)
	}

	private func chip(_ title: String, isOn: Bool, change: @escaping (inout PostFilter) -> Void) -> some View {
		Toggle(title, isOn: Binding(
			get: { isOn },
			set: { _ in
				var filter = model.filter
				change(&filter)
				Task { await model.setFilter(filter) }
			}
		))
		.toggleStyle(.button)
		.buttonStyle(.bordered)
		.buttonBorderShape(.capsule)
		.font(.subheadline.weight(.medium))
	}

	@ViewBuilder
	private var postsSection: some View {
		Divider()
		SectionHeading("Posts")
			.padding(.horizontal)
			.padding(.top, 16)
			.padding(.bottom, 4)
		filters
		if let problem = model.postsProblem {
			VStack(alignment: .leading, spacing: 8) {
				Text(problem)
				Button("Try again") {
					Task { await model.load() }
				}
			}
			.padding()
		} else if let posts = model.posts {
			PostsList(posts: posts, focusedPost: $focusedPost, command: command) { route = $0 }
		} else {
			ProgressView("Loading posts…")
				.frame(maxWidth: .infinity)
				.padding()
		}
	}
}

/// How you and they are connected, then Follow (or Unfollow, Withdraw
/// follow request, Unblock) and a menu with the rest: boosts and new-post
/// notifications as switches, mute and block.
private struct RelationshipControls: View {
	let model: RelationshipModel
	let account: Account
	let client: MastodonClient
	@Binding var confirmingBlock: Bool
	@State private var choosingLists = false
	@State private var namingThem = false
	@State private var nickname = ""
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	@Environment(\.feedback) private var feedback

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			if let status = model.status {
				Text(status)
					.font(.subheadline)
			}
			if let primary = model.primary {
				HStack(spacing: 8) {
					Button(model.title(primary)) { run(primary) }
						.buttonStyle(.borderedProminent)
						.disabled(model.isWorking)
					Menu {
						menuItems
					} label: {
						Label("More actions", systemImage: "ellipsis")
							.labelStyle(.iconOnly)
							.frame(minWidth: 28, minHeight: 28)
					}
					.buttonStyle(.bordered)
					.disabled(model.isWorking)
				}
			}
		}
		.confirmationDialog("Block \(model.name)?", isPresented: $confirmingBlock, titleVisibility: .visible) {
			Button("Block", role: .destructive) { run(.block) }
		}
		.alert("Nickname for \(model.name)", isPresented: $namingThem) {
			TextField("Nickname", text: $nickname)
			Button("Save") { setNickname(nickname) }
			if appearance?.text.nickname(for: account) != nil {
				Button("Remove nickname", role: .destructive) { setNickname("") }
			}
			Button("Cancel", role: .cancel) {}
		}
		.sheet(isPresented: $choosingLists) {
			ListMembershipView(name: model.name, membership: ListMembership(accountID: model.accountID, client: client))
		}
	}

	@ViewBuilder
	private var menuItems: some View {
		ForEach(model.more, id: \.self) { command in
			switch command {
			case .showBoosts, .hideBoosts:
				// On while boosts show; switching runs the other command.
				Toggle("Show boosts", isOn: Binding(get: { command == .hideBoosts }, set: { _ in run(command) }))
			case .notify, .stopNotifying:
				Toggle("Notify me of new posts", isOn: Binding(get: { command == .stopNotifying }, set: { _ in run(command) }))
			case .block:
				Button("Block", role: .destructive) { confirmingBlock = true }
			default:
				Button(model.title(command)) { run(command) }
			}
		}
		// Lists only take people you follow.
		if model.relationship?.following == true {
			Button("Lists…") { choosingLists = true }
		}
		Button("Nickname…") {
			nickname = appearance?.text.nickname(for: account) ?? ""
			namingThem = true
		}
	}

	private func setNickname(_ text: String) {
		guard let appearance else { return }
		appearance.text.nicknames = Nicknames.setting(text, for: account, in: appearance.text.nicknames)
		feedback?.done()
	}

	private func run(_ command: RelationshipModel.Command) {
		Task {
			let outcome = await model.run(command)
			guard !outcome.message.isEmpty else { return }
			if outcome.succeeded {
				feedback?.done()
			} else {
				feedback?.failed()
			}
			AccessibilityNotification.Announcement(outcome.message).post()
		}
	}
}

/// Someone's posts, page by page.
private struct PostsList: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	@Environment(LocalFilters.self) private var localFilters: LocalFilters?
	let posts: TimelineModel
	/// The post VoiceOver is on, for keyboard shortcuts.
	var focusedPost: AccessibilityFocusState<String?>.Binding
	/// The latest shortcut, for the post it targets.
	let command: PostCommand?
	let navigate: (Route) -> Void

	@ViewBuilder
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
				Text(posts.emptyMessage)
					.padding()
			}
			ForEach(posts.shownItems(local: localFilters), id: \.id) { status in
				StatusRow(
					status: status,
					label: posts.label(for: status, templates: appearance?.templates ?? .default, settings: appearance?.text ?? .default),
					summary: posts.summary(for: status, settings: appearance?.text ?? .default),
					navigate: navigate
				)
				.padding(.horizontal)
				.accessibilityFocused(focusedPost, equals: status.id)
				.environment(\.postCommand, command?.target == status.id ? command : nil)
				.environment(\.filterWarning, posts.verdict(for: status, local: localFilters).warning)
				.onAppear {
					if status.id == posts.shownItems(local: localFilters).last?.id {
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
