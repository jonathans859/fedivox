import ClientModel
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

/// The signed-in app: one tab per timeline, each with its own navigation.
/// The Notifications tab's badge is the unread count.
private struct MainTabs: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var unread: UnreadNotifications
	@State private var tab = MainTab.home
	@Environment(\.scenePhase) private var scenePhase

	private enum MainTab: Hashable {
		case home, notifications, timelines
	}

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		_unread = State(initialValue: UnreadNotifications(client: account.client(transport: services.transport, userAgent: services.userAgent)))
	}

	var body: some View {
		TabView(selection: $tab) {
			Tab("Home", systemImage: "house", value: MainTab.home) {
				NavigationStack {
					HomeTimelineView(account: account, services: services)
				}
			}
			Tab("Notifications", systemImage: "bell", value: MainTab.notifications) {
				NavigationStack {
					NotificationsView(account: account, services: services, unread: unread)
				}
			}
			.badge(unread.count ?? 0)
			Tab("Timelines", systemImage: "list.bullet", value: MainTab.timelines) {
				NavigationStack {
					TimelinesView(account: account, services: services)
				}
			}
		}
		.task { await unread.refresh() }
		.onChange(of: tab) { Task { await unread.refresh() } }
		.onChange(of: scenePhase) { _, phase in
			if phase == .active {
				Task { await unread.refresh() }
			}
		}
	}
}
