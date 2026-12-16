import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// One post in a list, drawn like any timeline: picture, name, handle, time,
/// text and counts. For VoiceOver it's a single element whose label comes
/// from the post template, with everything else as named actions. Activating
/// it opens the thread, or in a thread the post's details. It isn't a
/// button, so VoiceOver doesn't add "button" to every post.
struct StatusRow: View {
	@Environment(PostAppearance.self) private var appearance: PostAppearance?
	let status: Status
	let label: String
	let summary: PostSummary
	/// In a thread, activating a post opens its details: you're in its
	/// thread already. Elsewhere the setting decides.
	var inThread = false
	/// The post a thread was opened for.
	var isCurrent = false
	/// For a notification about the post: who did what, shown above it.
	var notice: Notice?
	/// For a notification: who did it is offered first among the profiles.
	var notification: MastodonNotification?
	/// Opens another screen: the post, a profile.
	let navigate: (Route) -> Void

	@Environment(Interactions.self) private var interactions: Interactions?
	@Environment(AppSettings.self) private var settings: AppSettings?
	@Environment(\.compose) private var compose
	@Environment(\.feedback) private var feedback
	@Environment(\.openURL) private var openURL
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
	@Environment(\.dynamicTypeSize) private var dynamicTypeSize
	@Environment(\.postCommand) private var postCommand
	/// The filters that put this post behind a warning, where it's listed.
	@Environment(\.filterWarning) private var filterWarning
	@State private var showsFiltered = false
	@Environment(\.locale) private var locale
	@State private var showingLinks = false
	@State private var choosingProfile = false

	var body: some View {
		if let filterWarning, !showsFiltered {
			filtered(filterWarning)
		} else {
			post
		}
	}

	/// A post one of your filters put behind a warning: who wrote it and
	/// which filter, until it's shown.
	private func filtered(_ warning: String) -> some View {
		VStack(alignment: .leading, spacing: 4) {
			Label("Filtered: \(warning)", systemImage: "eye.slash")
				.font(.subheadline.weight(.semibold))
			Text("Post by \(summary.name). Tap to show it.")
				.font(.subheadline)
		}
		.padding(.vertical, 6)
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
		.onTapGesture { showsFiltered = true }
		.accessibilityElement(children: .ignore)
		.accessibilityLabel("Filtered: \(warning). Post by \(summary.name).")
		.accessibilityIdentifier("post")
		.accessibilityAction(.default) { reveal() }
		.accessibilityAction(named: "Show post") { reveal() }
		.onChange(of: postCommand) { _, command in
			if command != nil {
				refuse("This post is filtered. Show it first.")
			}
		}
	}

	/// Shows the post; VoiceOver reads it again in full.
	private func reveal() {
		showsFiltered = true
		AccessibilityNotification.LayoutChanged().post()
	}

	private var post: some View {
		content
			.padding(.vertical, 6)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
			.onTapGesture { navigate(opens) }
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(label)
			.accessibilityIdentifier(isCurrent ? "currentPost" : "post")
			.accessibilityAction(.default) { navigate(opens) }
			// Named actions are the only VoiceOver path. They're listed in
			// reverse order of declaration, so this reads: Reply, Boost,
			// Quote (when allowed), Favourite, Bookmark, View details or View thread (whichever
			// activating doesn't do; neither in a thread), View profile, then
			// each link, mention and hashtag in the text ("Open @alice",
			// "Open #swift", "Open example.com/page"), Open in browser, Copy
			// link.
			.accessibilityActions {
				if let url = postURL {
					Button("Copy link") { copy(url) }
					Button("Open in browser") { openURL(url) }
				}
				if settings?.linksAsActions ?? true {
					ForEach(links.reversed(), id: \.title) { link in
						Button("Open \(link.title)") { open(link) }
					}
				} else if !links.isEmpty {
					Button("Open links") { showingLinks = true }
				}
				Button(people.count == 1 ? "View profile" : "View profiles") { viewProfile() }
				if let other = otherView {
					Button(other.name) { navigate(other.route) }
				}
				if let interactions {
					Button(Interaction.bookmark.actionName(isOn: interactions.isOn(.bookmark, for: status))) { act(.bookmark) }
					Button(Interaction.favourite.actionName(isOn: interactions.isOn(.favourite, for: status))) { act(.favourite) }
					if let compose, status.quotePermission != .none {
						Button("Quote") { compose(quoting: status) }
					}
					if Interactions.canBoost(status) {
						Button(Interaction.boost.actionName(isOn: interactions.isOn(.boost, for: status))) { act(.boost) }
					}
				}
				if let compose {
					Button("Reply") { compose(replyingTo: status) }
				}
			}
			// The same actions for touch, in reading order. Empty while
			// VoiceOver runs, or every action would be listed twice.
			.contextMenu {
				if !voiceOverEnabled {
					if let compose {
						Button("Reply") { compose(replyingTo: status) }
					}
					if let interactions {
						if Interactions.canBoost(status) {
							Button(Interaction.boost.actionName(isOn: interactions.isOn(.boost, for: status))) { act(.boost) }
						}
						if let compose, status.quotePermission != .none {
							Button("Quote") { compose(quoting: status) }
						}
						Button(Interaction.favourite.actionName(isOn: interactions.isOn(.favourite, for: status))) { act(.favourite) }
						Button(Interaction.bookmark.actionName(isOn: interactions.isOn(.bookmark, for: status))) { act(.bookmark) }
					}
					if let other = otherView {
						Button(other.name) { navigate(other.route) }
					}
					Button(people.count == 1 ? "View profile" : "View profiles") { viewProfile() }
					if !links.isEmpty {
						Button("Open links") { showingLinks = true }
					}
					if let url = postURL {
						Button("Open in browser") { openURL(url) }
						Button("Copy link") { copy(url) }
					}
				}
			}
			.onChange(of: postCommand) { _, command in
				if let command {
					perform(command.action)
				}
			}
			.confirmationDialog("Links", isPresented: $showingLinks) {
				ForEach(links.indices, id: \.self) { index in
					Button(links[index].title) { open(links[index]) }
				}
			}
			.confirmationDialog("Whose profile?", isPresented: $choosingProfile) {
				ForEach(people, id: \.self) { person in
					Button(person.label) { navigate(.profile(person.target)) }
				}
			}
			.environment(\.locale, postLocale ?? locale)
	}

	/// "Alice favourited your post", with a symbol and when.
	struct Notice {
		let line: String
		let systemImage: String
		let time: String
	}

	// MARK: Drawing

	private var content: some View {
		VStack(alignment: .leading, spacing: 6) {
			if let notice {
				HStack(alignment: .firstTextBaseline, spacing: 4) {
					Label(notice.line, systemImage: notice.systemImage)
						.font(.subheadline.weight(.semibold))
						.fixedSize(horizontal: false, vertical: true)
					Spacer(minLength: 8)
					Text(notice.time)
						.font(.subheadline)
						.foregroundStyle(Color.subtle)
				}
			}
			if let booster = summary.booster {
				Label(booster, systemImage: "arrow.2.squarepath")
					.font(.footnote.weight(.medium))
					.foregroundStyle(Color.subtle)
			}
			if dynamicTypeSize.isAccessibilitySize {
				// Too large for a picture beside the text: it goes on top.
				Avatar(url: summary.picture, initial: summary.initial, size: 56)
				postBody
			} else {
				HStack(alignment: .top, spacing: 12) {
					Avatar(url: summary.picture, initial: summary.initial)
					postBody
				}
			}
		}
	}

	private var postBody: some View {
		VStack(alignment: .leading, spacing: 4) {
			header
			if let replyTo = summary.replyTo {
				Text(replyTo)
					.font(.footnote)
					.foregroundStyle(Color.subtle)
			}
			if let warning = summary.contentWarning {
				Label(warning, systemImage: "exclamationmark.triangle")
					.font(.body.weight(.semibold))
			}
			if !summary.textHidden, !summary.text.isEmpty {
				Text(summary.text)
					.font(.body)
					.fixedSize(horizontal: false, vertical: true)
			}
			if summary.attachments != nil || summary.hasPoll {
				HStack(spacing: 12) {
					if let attachments = summary.attachments {
						Label(attachments, systemImage: "photo")
					}
					if summary.hasPoll {
						Label("Poll", systemImage: "chart.bar")
					}
				}
				.font(.footnote)
				.foregroundStyle(Color.subtle)
			}
			counts
		}
	}

	@ViewBuilder
	private var header: some View {
		if dynamicTypeSize.isAccessibilitySize {
			VStack(alignment: .leading, spacing: 2) {
				Text(summary.name).font(.headline)
				Text(summary.handle).font(.subheadline).foregroundStyle(Color.subtle)
				Text(summary.time).font(.subheadline).foregroundStyle(Color.subtle)
			}
		} else {
			HStack(alignment: .firstTextBaseline, spacing: 4) {
				Text(summary.name)
					.font(.headline)
					.lineLimit(1)
				Text(summary.handle)
					.font(.subheadline)
					.foregroundStyle(Color.subtle)
					.lineLimit(1)
					.truncationMode(.middle)
				Spacer(minLength: 8)
				Text(summary.time)
					.font(.subheadline)
					.foregroundStyle(Color.subtle)
			}
		}
	}

	/// Replies, boosts, favourites and bookmark, as buttons for touch.
	/// VoiceOver gets the same as named actions on the whole row.
	private var counts: some View {
		let shown = interactions?.applied(to: status).displayed ?? status.displayed
		return HStack(spacing: 28) {
			Button { compose?(replyingTo: status) } label: {
				count(shown.repliesCount, systemImage: "bubble.left")
					.frame(minHeight: 32)
					.contentShape(Rectangle())
			}
			.buttonStyle(.borderless)
			.disabled(compose == nil)
			if Interactions.canBoost(status) {
				countButton(.boost, count: shown.reblogsCount, isOn: shown.reblogged ?? false, systemImage: "arrow.2.squarepath", onImage: "arrow.2.squarepath", tint: .boosted)
			} else {
				count(shown.reblogsCount, systemImage: "lock")
			}
			countButton(.favourite, count: shown.favouritesCount, isOn: shown.favourited ?? false, systemImage: "star", onImage: "star.fill", tint: .favourited)
			countButton(.bookmark, count: nil, isOn: shown.bookmarked ?? false, systemImage: "bookmark", onImage: "bookmark.fill", tint: .accentColor)
		}
		.font(.footnote)
		.foregroundStyle(Color.subtle)
		.padding(.top, 2)
	}

	private func count(_ value: Int, systemImage: String) -> some View {
		HStack(spacing: 4) {
			Image(systemName: systemImage)
			if value > 0 {
				Text(value.formatted())
			}
		}
	}

	private func countButton(_ interaction: Interaction, count: Int?, isOn: Bool, systemImage: String, onImage: String, tint: Color) -> some View {
		Button { act(interaction) } label: {
			HStack(spacing: 4) {
				Image(systemName: isOn ? onImage : systemImage)
					.foregroundStyle(isOn ? tint : Color.subtle)
				if let count, count > 0 {
					Text(count.formatted())
				}
			}
			.frame(minHeight: 32)
			.contentShape(Rectangle())
		}
		.buttonStyle(.borderless)
		.disabled(interactions == nil)
	}

	// MARK: Language

	/// For a post in another language, when the setting is on: VoiceOver
	/// takes its voice from the row's locale.
	private var postLocale: Locale? {
		guard appearance?.readsPostLanguage == true,
			let language = readingLanguage(of: status.displayed.language, device: Locale.current.language.languageCode?.identifier)
		else { return nil }
		return Locale(identifier: language)
	}

	// MARK: Actions

	/// A keyboard shortcut pressed while this post was the current one.
	/// What can't be done is said, with the failure sound.
	private func perform(_ action: ShortcutAction) {
		switch action {
		case .reply:
			if let compose {
				compose(replyingTo: status)
			}
		case .boost:
			if interactions != nil, Interactions.canBoost(status) {
				act(.boost)
			} else {
				refuse("This post can't be boosted.")
			}
		case .quote:
			if let compose, status.quotePermission != .none {
				compose(quoting: status)
			} else {
				refuse("This post can't be quoted.")
			}
		case .favourite:
			act(.favourite)
		case .bookmark:
			act(.bookmark)
		case .viewProfile:
			viewProfile()
		case .viewThread:
			navigate(.thread(status))
		case .viewDetails:
			navigate(.post(status, fromThread: inThread))
		case .openLinks:
			if links.isEmpty {
				refuse("This post has no links.")
			} else {
				showingLinks = true
			}
		case .openInBrowser:
			if let url = postURL {
				openURL(url)
			}
		case .copyLink:
			if let url = postURL {
				copy(url)
			}
		case .newPost, .refresh, .search:
			break
		}
	}

	private func refuse(_ reason: String) {
		feedback?.failed()
		AccessibilityNotification.Announcement(reason).post()
	}

	/// What activating the post opens: in a thread its details, elsewhere
	/// what the setting says.
	private var opens: Route {
		if inThread {
			return .post(status, fromThread: true)
		}
		if settings?.postActivation == .details {
			return .post(status)
		}
		return .thread(status)
	}

	/// The view activating doesn't open, as an action. None in a thread.
	private var otherView: (name: String, route: Route)? {
		if inThread {
			return nil
		}
		if settings?.postActivation == .details {
			return ("View thread", .thread(status))
		}
		return ("View details", .post(status))
	}

	private var people: [PersonChoice] {
		PersonChoice.people(in: status, notification: notification, settings: appearance?.text ?? .default)
	}

	/// Straight to the profile when the post involves one person, otherwise
	/// a choice: the author, the booster, the people it mentions.
	private func viewProfile() {
		if people.count == 1, let only = people.first {
			navigate(.profile(only.target))
		} else {
			choosingProfile = true
		}
	}

	/// The post's page on its own server.
	private var postURL: URL? {
		let shown = status.displayed
		return shown.url ?? URL(string: shown.uri)
	}

	/// The links, mentions and hashtags in the text, each once, in order.
	private var links: [PostText.Link] {
		let shown = status.displayed
		var seen: Set<String> = []
		return PostText(html: shown.content, mentions: shown.mentions).links.filter {
			$0.url != nil && seen.insert($0.title.lowercased()).inserted
		}
	}

	/// A mention opens the profile and a hashtag its timeline, in the app;
	/// anything else in the browser.
	private func open(_ link: PostText.Link) {
		if let route = link.route(mentions: status.displayed.mentions) {
			navigate(route)
		} else if let url = link.url {
			openURL(url)
		}
	}

	/// Favourites, boosts or bookmarks. Once the server confirms: a tap, and
	/// VoiceOver is told the content changed so it fetches the post's
	/// actions again ("Remove favourite"). Then what happened is said.
	private func act(_ interaction: Interaction) {
		guard let interactions else { return }
		Task {
			let before = interactions.confirmedCount
			let said = await interactions.toggle(interaction, on: status)
			if interactions.confirmedCount > before {
				feedback?.done()
				AccessibilityNotification.LayoutChanged().post()
			} else if said != nil {
				feedback?.failed()
			}
			if let said {
				AccessibilityNotification.Announcement(said).post()
			}
		}
	}

	private func copy(_ url: URL) {
		UIPasteboard.general.url = url
		AccessibilityNotification.Announcement("Link copied.").post()
	}
}
