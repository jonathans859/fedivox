import ClientModel
import SwiftUI

extension View {
	/// New post and the Account menu (settings, sign out, version), on every
	/// tab's main screen.
	func accountToolbar(_ account: SignedInAccount, services: AppServices) -> some View {
		modifier(AccountToolbar(account: account, services: services))
	}
}

private struct AccountToolbar: ViewModifier {
	let account: SignedInAccount
	let services: AppServices
	@State private var confirmingSignOut = false
	@State private var showingSettings = false
	@Environment(\.compose) private var compose

	func body(content: Content) -> some View {
		content
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						compose?()
					} label: {
						Label("New post", systemImage: "square.and.pencil")
					}
					.keyboardShortcut("n", modifiers: .command)
				}
				ToolbarItem(placement: .topBarTrailing) {
					Menu {
						Button("Settings") { showingSettings = true }
						Button("Sign out of \(account.handle)", role: .destructive) {
							confirmingSignOut = true
						}
						// Which build is running, for testers.
						Text(services.versionDescription)
					} label: {
						Label("Account", systemImage: "person.crop.circle")
					}
				}
			}
			.sheet(isPresented: $showingSettings) {
				SettingsView(settings: services.settings, versionDescription: services.versionDescription)
			}
			.confirmationDialog("Sign out of \(account.handle)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
				Button("Sign out", role: .destructive) {
					Task { try? await services.signOut(account) }
				}
			}
	}
}
