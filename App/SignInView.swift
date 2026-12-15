import AuthenticationServices
import ClientModel
import SwiftUI

/// Server name, then the server's own sign-in page in a browser sheet.
struct SignInView: View {
	@Bindable var model: SignInModel
	var addingAnotherAccount = false
	var loadProblem: String?

	@Environment(\.webAuthenticationSession) private var webAuthenticationSession

	var body: some View {
		Form {
			Section {
				// A first-row heading instead of a section header: headers fail
				// the contrast audit, and this keeps rotor heading navigation.
				Text(addingAnotherAccount ? "Add an account" : "Sign in to Mastodon")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				TextField("Server", text: $model.server, prompt: Text("mastodon.social"))
					.accessibilityIdentifier("server")
					.textContentType(.URL)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.submitLabel(.go)
					.onSubmit(signIn)
				Button("Sign in", action: signIn)
					.disabled(model.step.isWorking)
			}
			if let message = model.step.message ?? loadProblem {
				Section {
					Text(message)
						.foregroundStyle(.primary)
				}
			}
		}
		.navigationTitle(AppInfo.displayName)
		.onChange(of: model.step) { _, step in
			// The result arrives after the button press, with nothing focused
			// that would speak it.
			if case .failed(let message) = step {
				AccessibilityNotification.Announcement(message).post()
			}
		}
	}

	private func signIn() {
		Task {
			await model.signIn(addingAnotherAccount: addingAnotherAccount) { url, scheme in
				do {
					return try await webAuthenticationSession.authenticate(
						using: url,
						callback: .customScheme(scheme),
						// Shares Safari's cookies, so someone already signed in
						// to their server there only has to approve.
						preferredBrowserSession: .shared,
						additionalHeaderFields: [:]
					)
				} catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
					throw CancellationError()
				}
			}
		}
	}
}
