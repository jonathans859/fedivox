import ClientModel
import SwiftUI

/// The app's settings.
struct SettingsView: View {
	@Bindable var settings: AppSettings
	let versionDescription: String
	let account: SignedInAccount
	let signOut: () async -> Void
	@State private var confirmingSignOut = false
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			Form {
				Section {
					// A first-row heading: section headers fail the contrast
					// audit, and this keeps rotor heading navigation.
					Text("Posts")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					Picker("Activating a post opens", selection: $settings.postActivation) {
						ForEach(PostActivation.allCases, id: \.self) { activation in
							Text(activation.name).tag(activation)
						}
					}
					.pickerStyle(.menu)
				}
				Section {
					NavigationLink {
						TabsSettingsView(settings: settings)
					} label: {
						Label("Tabs", systemImage: "rectangle.split.3x1")
					}
				}
				Section {
					Text("Account")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					Button("Sign out of \(account.handle)", role: .destructive) {
						confirmingSignOut = true
					}
				}
				Section {
					Text(versionDescription)
				}
			}
			.confirmationDialog("Sign out of \(account.handle)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
				Button("Sign out", role: .destructive) {
					Task {
						dismiss()
						await signOut()
					}
				}
			}
			.navigationTitle("Settings")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") { dismiss() }
				}
			}
		}
	}
}
