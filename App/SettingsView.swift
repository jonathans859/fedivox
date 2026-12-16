import ClientModel
import MastodonAPI
import SwiftUI
import UIKit

/// The app's settings: the Settings tab. One row per page, so each page
/// stays short.
struct SettingsView: View {
	@Bindable var settings: AppSettings
	let appearance: PostAppearance
	let versionDescription: String
	let account: SignedInAccount
	let accounts: AccountStore
	let signIn: SignInModel
	let client: MastodonClient
	let push: PushModel
	let sounds: NotificationSounds
	let signOut: (SignedInAccount) async -> Void
	@Environment(LocalFilters.self) private var localFilters

	var body: some View {
		List {
			NavigationLink {
				GeneralSettingsView(settings: settings)
			} label: {
				Label("General", systemImage: "gearshape")
			}
			NavigationLink {
				AppearanceSettingsView(appearance: appearance)
			} label: {
				Label("Appearance", systemImage: "textformat")
			}
			NavigationLink {
				NotificationSettingsView(push: push)
			} label: {
				Label("Notifications", systemImage: "bell")
			}
			NavigationLink {
				FilterPlacesView(client: client, local: localFilters)
			} label: {
				Label("Filters", systemImage: "line.3.horizontal.decrease.circle")
			}
			NavigationLink {
				KeyboardSettingsView(settings: settings)
			} label: {
				Label("Keyboard", systemImage: "keyboard")
			}
			NavigationLink {
				SoundSettingsView(settings: settings, sounds: sounds)
			} label: {
				Label("Sounds", systemImage: "speaker.wave.2")
			}
			NavigationLink {
				AccountSettingsView(account: account, accounts: accounts, signIn: signIn, client: client, signOut: signOut)
			} label: {
				Label("Account", systemImage: "person.crop.circle")
			}
			NavigationLink {
				AboutView(versionDescription: versionDescription)
			} label: {
				Label("About", systemImage: "info.circle")
			}
		}
		.navigationTitle("Settings")
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// How posts behave, and live updates.
private struct GeneralSettingsView: View {
	@Bindable var settings: AppSettings

	var body: some View {
		Form {
			Picker("Activating a post opens", selection: $settings.postActivation) {
				ForEach(PostActivation.allCases, id: \.self) { activation in
					Text(activation.name).tag(activation)
				}
			}
			.pickerStyle(.menu)
			Toggle("Each link in a post as its own action", isOn: $settings.linksAsActions)
			Toggle("Live updates", isOn: $settings.liveUpdates)
		}
		.navigationTitle("General")
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// Push notifications: on or off, from whom, and which kinds.
private struct NotificationSettingsView: View {
	let push: PushModel
	@Environment(\.openURL) private var openURL

	var body: some View {
		Form {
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
		// A failed change leaves the switch as it was; say why.
		.onChange(of: push.problem) { _, problem in
			if let problem {
				AccessibilityNotification.Announcement(problem).post()
			}
		}
		.navigationTitle("Notifications")
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// Every sound in one place: the in-app sounds, and one per kind of
/// notification.
private struct SoundSettingsView: View {
	@Bindable var settings: AppSettings
	let sounds: NotificationSounds

	var body: some View {
		Form {
			Toggle("In-app sounds", isOn: $settings.uiSounds)
			NavigationLink("Notification sounds") {
				NotificationSoundsView(sounds: sounds)
			}
		}
		.navigationTitle("Sounds")
		.navigationBarTitleDisplayMode(.inline)
	}
}

private struct AccountSettingsView: View {
	let account: SignedInAccount
	let accounts: AccountStore
	let signIn: SignInModel
	let client: MastodonClient
	let signOut: (SignedInAccount) async -> Void
	@State private var signingOut: SignedInAccount?
	@Environment(\.feedback) private var feedback

	var body: some View {
		Form {
			Section {
				Text("Accounts")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				// The one in use, then the others to switch to.
				ForEach(accounts.accounts) { other in
					if other.id == account.id {
						LabeledContent(other.handle) {
							Text("In use")
								.foregroundStyle(.primary)
						}
						.accessibilityAction(named: "Sign out") { signingOut = other }
					} else {
						Button("Switch to \(other.handle)") {
							feedback?.done()
							try? accounts.switchTo(other.id)
						}
						.accessibilityAction(named: "Sign out") { signingOut = other }
					}
				}
				NavigationLink("Add an account") {
					SignInView(model: signIn, addingAnotherAccount: true)
				}
			}
			Section {
				NavigationLink("Follow requests") {
					AccountListView(title: "Follow requests", model: .followRequests(client: client), client: client, actions: [.accept(client), .decline(client)])
				}
				NavigationLink("Muted people") {
					AccountListView(title: "Muted people", model: .hidden(.unmute, client: client), client: client, actions: [.unmute(client)])
				}
				NavigationLink("Blocked people") {
					AccountListView(title: "Blocked people", model: .hidden(.unblock, client: client), client: client, actions: [.unblock(client)])
				}
				NavigationLink("Followed hashtags") {
					FollowedHashtagsView(client: client)
				}
			}
			Button("Sign out of \(account.handle)", role: .destructive) {
				signingOut = account
			}
			.foregroundStyle(Color.destructive)
		}
		.confirmationDialog("Sign out of \(signingOut?.handle ?? "")?", isPresented: Binding(
			get: { signingOut != nil },
			set: { if !$0 { signingOut = nil } }
		), titleVisibility: .visible) {
			Button("Sign out", role: .destructive) {
				if let leaving = signingOut {
					Task { await signOut(leaving) }
				}
			}
		}
		.navigationTitle("Account")
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// The version, for telling builds apart, and the credits.
private struct AboutView: View {
	let versionDescription: String

	var body: some View {
		Form {
			Text(versionDescription)
			if let sounds = URL(string: "https://notificationsounds.com") {
				Link("Sounds from notificationsounds.com, CC BY 4.0", destination: sounds)
			}
		}
		.navigationTitle("About")
		.navigationBarTitleDisplayMode(.inline)
	}
}
