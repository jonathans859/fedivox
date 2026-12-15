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

/// The signed-in app: the tabs chosen in Settings, each with its own
/// navigation. The Notifications tab's badge is the unread count.
private struct MainTabs: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var unread: UnreadNotifications
	@State private var selection: String
	@Environment(\.scenePhase) private var scenePhase

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		_unread = State(initialValue: UnreadNotifications(client: account.client(transport: services.transport, userAgent: services.userAgent)))
		_selection = State(initialValue: services.settings.tabs.first?.id ?? AppTab.home.id)
	}

	var body: some View {
		TabView(selection: $selection) {
			ForEach(services.settings.tabs) { tab in
				Tab(tab.title, systemImage: tab.systemImage, value: tab.id) {
					NavigationStack {
						TabRoot(tab: tab, account: account, services: services, unread: unread)
					}
				}
				.badge(tab.kind == .notifications ? unread.count ?? 0 : 0)
			}
		}
		.task { await unread.refresh() }
		.onChange(of: selection) { Task { await unread.refresh() } }
		.onChange(of: services.settings.tabs) { _, tabs in
			// The open tab was removed: go to the first.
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
}

/// The main screen of a tab.
private struct TabRoot: View {
	let tab: AppTab
	let account: SignedInAccount
	let services: AppServices
	let unread: UnreadNotifications

	var body: some View {
		switch tab.kind {
		case .home:
			HomeTimelineView(account: account, services: services)
		case .notifications:
			NotificationsView(account: account, services: services, unread: unread)
		case .timelines:
			TimelinesView(account: account, services: services)
		case .mentions:
			MentionsScreen(client: client)
				.accountToolbar(account, services: services)
		default:
			if let timeline = tab.statusTimeline {
				StatusTimelineScreen(timeline, title: tab.title, client: client)
					.accountToolbar(account, services: services)
			}
		}
	}

	private var client: MastodonClient {
		account.client(transport: services.transport, userAgent: services.userAgent)
	}
}

extension AppTab {
	var systemImage: String {
		switch kind {
		case .home: "house"
		case .notifications: "bell"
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
