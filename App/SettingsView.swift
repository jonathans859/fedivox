import ClientModel
import SwiftUI

/// The app's settings.
struct SettingsView: View {
	@Bindable var settings: AppSettings
	let versionDescription: String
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
					Text(versionDescription)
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
