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
				// Vertical, so the field grows with the text size instead of
				// cutting it off. Return still signs in (see `server`).
				TextField("Server", text: server, prompt: Text("mastodon.social"), axis: .vertical)
					.lineLimit(1...3)
					.accessibilityIdentifier("server")
					.textContentType(.URL)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
					.submitLabel(.go)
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

	/// The server name. A vertical field takes Return as a new line, so a
	/// new line means "sign in" and is never kept.
	private var server: Binding<String> {
		Binding(
			get: { model.server },
			set: { text in
				if text.contains("\n") {
					model.server = text.replacingOccurrences(of: "\n", with: "")
					signIn()
				} else {
					model.server = text
				}
			}
		)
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
