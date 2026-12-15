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
private struct MainTabs: View {
	let account: SignedInAccount
	let services: AppServices

	var body: some View {
		TabView {
			Tab("Home", systemImage: "house") {
				NavigationStack {
					HomeTimelineView(account: account, services: services)
				}
			}
			Tab("Notifications", systemImage: "bell") {
				NavigationStack {
					NotificationsView(account: account, services: services)
				}
			}
		}
	}
}
