import ClientModel
import MastodonAPI
import SwiftUI

extension View {
	/// The bar of every tab's main screen: My profile in the top left corner,
	/// the title in the middle, Settings in the top right corner, with New
	/// post just before it where `newPost` is set (Home) and Edit where
	/// `editButton` is (Timelines; not while VoiceOver runs, which moves
	/// with actions instead).
	func accountToolbar(_ account: SignedInAccount, services: AppServices, newPost: Bool = false, editButton: Bool = false) -> some View {
		modifier(AccountToolbar(account: account, services: services, newPost: newPost, editButton: editButton))
	}
}

private struct AccountToolbar: ViewModifier {
	let account: SignedInAccount
	let services: AppServices
	let newPost: Bool
	let editButton: Bool
	@State private var showingSettings = false
	@State private var showingProfile = false
	@Environment(\.compose) private var compose
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	func body(content: Content) -> some View {
		content
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Button {
						showingProfile = true
					} label: {
						Label("My profile", systemImage: "person.crop.circle")
					}
					.keyboardShortcut("p", modifiers: [.command, .shift])
				}
				if editButton && !voiceOverEnabled {
					ToolbarItem(placement: .topBarTrailing) {
						EditButton()
					}
				}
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
			.navigationDestination(isPresented: $showingProfile) {
				ProfileView(
					target: ProfileTarget(id: account.accountID, acct: account.username, account: nil),
					client: account.client(transport: services.transport, userAgent: services.userAgent)
				)
			}
			.sheet(isPresented: $showingSettings) {
				SettingsView(settings: services.settings, versionDescription: services.versionDescription, account: account) {
					try? await services.signOut(account)
				}
			}
	}
}

extension EnvironmentValues {
	/// The signed-in account's id on its server, to tell your own profile.
	@Entry var signedInAccountID: String? = nil
}
