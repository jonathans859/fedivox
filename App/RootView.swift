import ClientModel
import MastodonAPI
import SwiftUI

/// Sign-in until an account exists, then the tabs.
struct RootView: View {
	let services: AppServices
	@State private var composing: ComposeRequest?

	var body: some View {
		Group {
			if let account = services.accounts.current {
				if services.accounts.rejectedIDs.contains(account.id) {
					// The server no longer accepts this login: sign in again,
					// with the server filled in. Signing in replaces it.
					NavigationStack {
						SignInView(model: services.signIn, loadProblem: services.accounts.rejectionMessage(for: account))
							.onAppear { services.signIn.server = account.server.host() ?? "" }
					}
				} else {
					MainTabs(account: account, services: services)
						// A different account gets fresh timelines.
						.id(account.id)
				}
			} else {
				NavigationStack {
					SignInView(model: services.signIn, loadProblem: services.accounts.loadProblem)
				}
			}
		}
		.environment(services.accounts.current.map { services.interactions(for: $0) })
		.environment(services.settings)
		.environment(\.isOnline, services.isOnline)
		.environment(\.signedInAccountID, services.accounts.current?.accountID)
		.environment(\.feedback, services.feedback)
		.environment(services.appearance)
		.environment(services.localFilters)
		.environment(services.shortcutRecording)
		.environment(\.compose, services.accounts.current == nil ? nil : ComposeAction { composing = $0 })
		.environment(\.shortcutsActive, composing == nil)
		.sheet(item: $composing) { request in
			if let account = services.accounts.current {
				ComposeView(model: ComposeModel(
					replyingTo: request.replyTo,
					quoting: request.quoting,
					ownAcct: account.username,
					client: account.client(transport: services.transport, userAgent: services.userAgent)
				))
				.environment(services.interactions(for: account))
			}
		}
	}
}

/// The signed-in app: the timelines given tabs on the Timelines tab, in
/// its order, then Timelines, My profile and Settings, in a tab bar that
/// scrolls sideways when they don't fit. Each tab has its own navigation
/// and is built the first time it's opened, then kept (TabContainer). The Notifications
/// tab's badge is the unread count.
private struct MainTabs: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var unread: UnreadNotifications
	@State private var directory: TimelineDirectory
	@State private var selection: String
	/// New posts and notifications as they happen; nil in demo mode.
	@State private var live: LiveUpdates?
	@Environment(\.scenePhase) private var scenePhase
	@Environment(\.compose) private var compose

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		let client = account.client(transport: services.transport, userAgent: services.userAgent)
		_unread = State(initialValue: UnreadNotifications(client: client))
		_directory = State(initialValue: TimelineDirectory(client: client))
		let first = services.layout(for: account).tabBar.first?.id ?? AppTab.timelines.id
		_selection = State(initialValue: first)
		_live = State(initialValue: services.live(for: account))
	}

	private var layout: TimelineLayout { services.layout(for: account) }

	var body: some View {
		let tabs = layout.tabBar
		TabContainer(tabs: tabs, selection: selection) { tab in
			AnyView(
				NavigationStack {
					TabRoot(tab: tab, account: account, services: services, unread: unread, directory: directory)
				}
				// Everything the screens read from the environment: a hosted
				// tab doesn't inherit it (see TabContainer).
				.environment(services.interactions(for: account))
				.environment(services.settings)
				.environment(\.isOnline, services.isOnline)
				.environment(\.signedInAccountID, account.accountID)
				.environment(\.compose, compose)
				.environment(\.selectTab, SelectTabAction { select($0) })
				.environment(live)
				.environment(\.feedback, services.feedback)
				.environment(services.appearance)
				.environment(services.localFilters)
				.environment(services.shortcutRecording)
			)
		}
		// The navigation bars reach under the status bar, as in any app.
		.ignoresSafeArea(.container, edges: .top)
		.safeAreaInset(edge: .bottom, spacing: 0) {
			ScrollingTabBar(items: tabs.map { tab in
				TabBarItem(
					id: tab.id,
					title: tab.title,
					systemImage: tab.systemImage,
					badge: tab.kind == .notifications ? unread.count ?? 0 : 0
				)
			}, selection: selection) { select($0) }
			.background(Color(uiColor: .systemBackground).ignoresSafeArea(edges: .bottom))
		}
		.background {
			TabShortcuts(tabs: tabs) { select($0) }
		}
		.environment(\.selectTab, SelectTabAction { select($0) })
		.task {
			let push = services.push(for: account)
			async let counted: Void = unread.refresh()
			// Keeps the push subscription pointed at this device.
			async let pushed: Void = push.load()
			await loadDirectory()
			await counted
			await pushed
		}
		.onChange(of: services.pendingTab, initial: true) { _, tab in
			if let tab, tabs.contains(where: { $0.id == tab }) {
				select(tab)
				services.pendingTab = nil
			}
		}
		.onChange(of: selection) { Task { await unread.refresh() } }
		// Connected only while the app is in front, online, and the setting
		// is on.
		.task { updateLive() }
		.onChange(of: services.settings.liveUpdates) { updateLive() }
		.onChange(of: services.isOnline) { updateLive() }
		.task(id: live.map(ObjectIdentifier.init)) {
			// A new notification, or some missed: count the unread again.
			guard let live else { return }
			for await signal in live.signals(for: .user) {
				switch signal {
				case .event(.notification), .missedEvents:
					await unread.refresh()
				case .event:
					break
				}
			}
		}
		.onChange(of: layout.tabBar) { _, tabs in
			// The open tab was taken away: go to the first.
			if !tabs.contains(where: { $0.id == selection }), let first = tabs.first {
				select(first.id)
			}
		}
		.onChange(of: scenePhase) { _, phase in
			if phase == .active {
				Task { await unread.refresh() }
			}
			updateLive()
		}
	}

	private func updateLive() {
		guard let live else { return }
		if services.settings.liveUpdates, services.isOnline, scenePhase == .active {
			live.start()
		} else {
			live.stop()
		}
	}

	private func select(_ id: String) {
		selection = id
	}

	/// Lists and followed hashtags, brought into the layout once both
	/// loaded (a failure mustn't remove their tabs).
	private func loadDirectory() async {
		await directory.load()
		if directory.problem == nil {
			layout.update(lists: directory.lists, hashtags: directory.hashtags)
		}
	}
}

/// Keyboard shortcuts for the tabs: Command-1 to 9 in tab bar order,
/// Command-Shift-P for My profile and Command-comma for Settings, plus New
/// post and Search as set in Settings. Invisible buttons; the titles show
/// in the iPad's shortcut overlay.
private struct TabShortcuts: View {
	let tabs: [AppTab]
	let select: (String) -> Void
	@Environment(\.compose) private var compose
	@Environment(\.shortcutsActive) private var active
	@Environment(ShortcutRecording.self) private var recording: ShortcutRecording?

	var body: some View {
		ShortcutButtons(actions: [.newPost, .search]) { action in
			switch action {
			case .newPost: compose?()
			case .search: select(AppTab.search.id)
			default: break
			}
		}
		ZStack {
			ForEach(Array(tabs.prefix(9).enumerated()), id: \.element.id) { index, tab in
				Button(tab.title) { select(tab.id) }
					.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
			}
			Button(AppTab.profile.title) { select(AppTab.profile.id) }
				.keyboardShortcut("p", modifiers: [.command, .shift])
			Button(AppTab.settings.title) { select(AppTab.settings.id) }
				.keyboardShortcut(",", modifiers: .command)
		}
		.disabled(!active || recording?.isRecording == true)
		.opacity(0)
		.frame(width: 0, height: 0)
		.accessibilityHidden(true)
	}
}

/// The main screen of a tab.
private struct TabRoot: View {
	let tab: AppTab
	let account: SignedInAccount
	let services: AppServices
	let unread: UnreadNotifications
	let directory: TimelineDirectory

	var body: some View {
		switch tab.kind {
		case .home:
			HomeTimelineView(account: account, services: services)
		case .notifications:
			NotificationsView(account: account, services: services, unread: unread)
		case .timelines:
			TimelinesView(account: account, services: services, directory: directory)
		case .search:
			SearchView(client: client)
				.tabToolbar()
		case .profile:
			ProfileView(target: ProfileTarget(id: account.accountID, acct: account.username, account: nil), client: client)
				.navigationBarTitleDisplayMode(.inline)
		case .settings:
			SettingsView(settings: services.settings, appearance: services.appearance, versionDescription: services.versionDescription, account: account, accounts: services.accounts, signIn: services.signIn, client: client, push: services.push(for: account), sounds: services.notificationSounds) { account in
				try? await services.signOut(account)
			}
		default:
			TimelineScreen(tab: tab, client: client)
				.tabToolbar()
		}
	}

	private var client: MastodonClient {
		account.client(transport: services.transport, userAgent: services.userAgent)
	}
}

/// Switches to a tab, by its id.
struct SelectTabAction: Sendable {
	let run: @MainActor @Sendable (String) -> Void

	@MainActor func callAsFunction(_ id: String) {
		run(id)
	}
}

extension EnvironmentValues {
	@Entry var selectTab: SelectTabAction? = nil
}

extension AppTab {
	var systemImage: String {
		switch kind {
		case .home: "house"
		case .notifications: "bell"
		case .search: "magnifyingglass"
		case .timelines: "list.bullet"
		case .profile: "person.crop.circle"
		case .settings: "gearshape"
		case .mentions: "at"
		case .directMessages: "envelope"
		case .bookmarks: "bookmark"
		case .favourites: "star"
		case .local: "building.2"
		case .federated: "globe"
		case .list: "list.bullet.rectangle"
		case .hashtag: "number"
		}
	}
}
