import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// The app's settings: the Settings tab.
struct SettingsView: View {
	@Bindable var settings: AppSettings
	let versionDescription: String
	let account: SignedInAccount
	let push: PushModel
	let sounds: NotificationSounds
	let signOut: () async -> Void
	@State private var confirmingSignOut = false
	@Environment(\.openURL) private var openURL

	var body: some View {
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
				Toggle("Each link in a post as its own action", isOn: $settings.linksAsActions)
				Toggle("Live updates", isOn: $settings.liveUpdates)
				Toggle("In-app sounds", isOn: $settings.uiSounds)
			}
			Section {
				Text("Notifications")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				Toggle("Push notifications", isOn: Binding(
					get: { push.phase == .on },
					set: { on in Task { await push.setOn(on) } }
				))
				.disabled(push.phase == .loading || push.working)
				if push.phase == .on {
					Picker("From", selection: Binding(
						get: { push.policy },
						set: { policy in Task { await push.setPolicy(policy) } }
					)) {
						ForEach(PushPolicy.allCases, id: \.self) { policy in
							Text(PushModel.title(for: policy)).tag(policy)
						}
					}
					.pickerStyle(.menu)
					NavigationLink("Sounds") {
						NotificationSoundsView(sounds: sounds)
					}
					ForEach(PushModel.kinds, id: \.self) { kind in
						Toggle(PushModel.title(for: kind), isOn: Binding(
							get: { push.alerts.contains(kind) },
							set: { on in Task { await push.setAlert(kind, on: on) } }
						))
					}
				}
				if let problem = push.problem {
					Text(problem)
				}
				if push.permissionDenied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
					Button("Open notification settings") {
						openURL(url)
					}
				}
			}
			Section {
				Text("Account")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				Button("Sign out of \(account.handle)", role: .destructive) {
					confirmingSignOut = true
				}
				.foregroundStyle(Color.destructive)
			}
			Section {
				Text(versionDescription)
			}
		}
		.confirmationDialog("Sign out of \(account.handle)?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
			Button("Sign out", role: .destructive) {
				Task { await signOut() }
			}
		}
		// A failed change leaves the switch as it was; say why.
		.onChange(of: push.problem) { _, problem in
			if let problem {
				AccessibilityNotification.Announcement(problem).post()
			}
		}
		.navigationTitle("Settings")
		.navigationBarTitleDisplayMode(.inline)
	}
}
