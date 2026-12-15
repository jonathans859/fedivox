import ClientModel
import MastodonAPI
import SwiftUI

/// Sign-in until an account exists, then the tabs: Home and Notifications.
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
		.environment(\.compose, services.accounts.current == nil ? nil : ComposeAction { composing = ComposeRequest(replyTo: $0) })
		.sheet(item: $composing) { request in
			if let account = services.accounts.current {
				ComposeView(model: ComposeModel(
					replyingTo: request.replyTo,
					ownAcct: account.username,
					client: account.client(transport: services.transport, userAgent: services.userAgent)
				))
				.environment(services.interactions(for: account))
			}
		}
	}
}

/// The signed-in app: the timelines given tabs on the Timelines tab, in
/// its order, then Timelines. Each tab has its own navigation. The
/// Notifications tab's badge is the unread count.
private struct MainTabs: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var unread: UnreadNotifications
	@State private var directory: TimelineDirectory
	@State private var selection: String
	@Environment(\.scenePhase) private var scenePhase

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		let client = account.client(transport: services.transport, userAgent: services.userAgent)
		_unread = State(initialValue: UnreadNotifications(client: client))
		_directory = State(initialValue: TimelineDirectory(client: client))
		_selection = State(initialValue: services.layout(for: account).tabBar.first?.id ?? AppTab.timelines.id)
	}

	private var layout: TimelineLayout { services.layout(for: account) }

	var body: some View {
		TabView(selection: $selection) {
			ForEach(layout.tabBar) { tab in
				Tab(tab.title, systemImage: tab.systemImage, value: tab.id, role: tab.kind == .search ? .search : nil) {
					NavigationStack {
						TabRoot(tab: tab, account: account, services: services, unread: unread, directory: directory)
					}
				}
				.badge(tab.kind == .notifications ? unread.count ?? 0 : 0)
			}
		}
		.environment(\.selectTab, SelectTabAction { selection = $0 })
		.task {
			async let counted: Void = unread.refresh()
			await loadDirectory()
			await counted
		}
		.onChange(of: selection) { Task { await unread.refresh() } }
		.onChange(of: layout.tabBar) { _, tabs in
			// The open tab was taken away: go to the first.
			if !tabs.contains(where: { $0.id == selection }), let first = tabs.first {
				selection = first.id
			}
		}
		.onChange(of: scenePhase) { _, phase in
			if phase == .active {
				Task { await unread.refresh() }
			}
		}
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
			SearchView(client: account.client(transport: services.transport, userAgent: services.userAgent))
				.accountToolbar(account, services: services)
		default:
			TimelineScreen(tab: tab, client: account.client(transport: services.transport, userAgent: services.userAgent))
				.accountToolbar(account, services: services)
		}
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
		case .mentions: "at"
		case .bookmarks: "bookmark"
		case .favourites: "star"
		case .local: "building.2"
		case .federated: "globe"
		case .list: "list.bullet.rectangle"
		case .hashtag: "number"
		}
	}
}
