import ClientModel
import SwiftUI

/// Sign-in until an account exists, then the home timeline.
struct RootView: View {
	let services: AppServices
	@State private var composing: ComposeRequest?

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
