import ClientModel
import SwiftUI

/// Sign-in until an account exists, then the home timeline.
struct RootView: View {
	let services: AppServices

	var body: some View {
		NavigationStack {
			if let account = services.accounts.current {
				HomeTimelineView(account: account, services: services)
					// A different account gets a fresh timeline.
					.id(account.id)
			} else {
				SignInView(model: services.signIn, loadProblem: services.accounts.loadProblem)
			}
		}
	}
}
