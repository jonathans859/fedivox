import ClientModel
import SwiftUI

extension View {
	/// Settings in the top right corner of every tab's main screen, with New
	/// post just before it where `newPost` is set (Home).
	func accountToolbar(_ account: SignedInAccount, services: AppServices, newPost: Bool = false) -> some View {
		modifier(AccountToolbar(account: account, services: services, newPost: newPost))
	}
}

private struct AccountToolbar: ViewModifier {
	let account: SignedInAccount
	let services: AppServices
	let newPost: Bool
	@State private var showingSettings = false
	@Environment(\.compose) private var compose

	func body(content: Content) -> some View {
		content
			.toolbar {
				if newPost {
					ToolbarItem(placement: .topBarTrailing) {
						Button {
							compose?()
						} label: {
							Label("New post", systemImage: "square.and.pencil")
						}
						.keyboardShortcut("n", modifiers: .command)
					}
				}
				// Declared last, so it's the item in the corner.
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						showingSettings = true
					} label: {
						Label("Settings", systemImage: "gearshape")
					}
					.keyboardShortcut(",", modifiers: .command)
				}
			}
			.sheet(isPresented: $showingSettings) {
				SettingsView(settings: services.settings, versionDescription: services.versionDescription, account: account) {
					try? await services.signOut(account)
				}
			}
	}
}
