import SwiftUI

extension View {
	/// The bar of every tab's main screen: the title in the middle, New post
	/// in the top right corner where `newPost` is set (Home), and Edit where
	/// `editButton` is (Timelines; not while VoiceOver runs, which moves with
	/// actions instead). My profile and Settings are tabs.
	func tabToolbar(newPost: Bool = false, editButton: Bool = false) -> some View {
		modifier(TabToolbar(newPost: newPost, editButton: editButton))
	}
}

private struct TabToolbar: ViewModifier {
	let newPost: Bool
	let editButton: Bool
	@Environment(\.compose) private var compose
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	func body(content: Content) -> some View {
		content
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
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
			}
	}
}

extension EnvironmentValues {
	/// The signed-in account's id on its server, to tell your own profile.
	@Entry var signedInAccountID: String? = nil
}
