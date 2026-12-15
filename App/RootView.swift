import ClientModel
import SwiftUI

/// Sign-in until an account exists, then the home timeline.
struct RootView: View {
	let services: AppServices

	var body: some View {
		NavigationStack {
			if let account = services.accounts.current {
				if services.accounts.rejectedIDs.contains(account.id) {
					// The server no longer accepts this login: sign in again,
					// with the server filled in. Signing in replaces it.
					SignInView(model: services.signIn, loadProblem: services.accounts.rejectionMessage(for: account))
						.onAppear { services.signIn.server = account.server.host() ?? "" }
				} else {
					HomeTimelineView(account: account, services: services)
						// A different account gets a fresh timeline.
						.id(account.id)
				}
			} else {
				SignInView(model: services.signIn, loadProblem: services.accounts.loadProblem)
			}
		}
		.environment(services.accounts.current.map { services.interactions(for: $0) })
	}
}
