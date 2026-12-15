import ClientModel
import SwiftUI

/// Sign-in until an account exists, then the signed-in screens.
struct RootView: View {
	let services: AppServices

	var body: some View {
		NavigationStack {
			if let account = services.accounts.current {
				AccountHomeView(account: account, services: services)
			} else {
				SignInView(model: services.signIn, loadProblem: services.accounts.loadProblem)
			}
		}
	}
}

/// Stands in for the home timeline (#14): who is signed in, and signing out.
struct AccountHomeView: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var confirmingSignOut = false

	var body: some View {
		List {
			Text("Signed in as \(account.displayName.isEmpty ? account.username : account.displayName), \(account.handle).")
				.font(.headline)
				.accessibilityAddTraits(.isHeader)
			Button("Sign out", role: .destructive) {
				confirmingSignOut = true
			}
		}
		.navigationTitle(AppInfo.displayName)
		.confirmationDialog("Sign out of \(account.handle)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
			Button("Sign out", role: .destructive) {
				Task {
					try? await services.signOut(account)
				}
			}
		}
	}
}
