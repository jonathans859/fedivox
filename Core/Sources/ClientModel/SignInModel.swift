import Foundation
import MastodonAPI
import Observation

/// Signing in to a server: register the app there (once), open the server's
/// sign-in page, exchange the code for a token, check who signed in, save it.
@MainActor
@Observable
public final class SignInModel {
	public enum Step: Equatable, Sendable {
		case idle
		case contactingServer
		case waitingForBrowser
		case finishing
		case failed(String)

		/// What the screen shows and VoiceOver reads while it waits.
		public var message: String? {
			switch self {
			case .idle: nil
			case .contactingServer: "Contacting the server…"
			case .waitingForBrowser: "Waiting for you to sign in on the server's page…"
			case .finishing: "Finishing signing in…"
			case .failed(let message): message
			}
		}

		public var isWorking: Bool {
			switch self {
			case .contactingServer, .waitingForBrowser, .finishing: true
			case .idle, .failed: false
			}
		}
	}

	/// Opens the sign-in page and returns the URL the server redirected to.
	/// Throws `CancellationError` when the person closes the page.
	public typealias Authenticate = @MainActor (_ url: URL, _ callbackScheme: String) async throws -> URL

	public static let callbackScheme = "fedivox"
	public static let redirectURI = "fedivox://oauth"
	/// Everything later milestones need, so nobody has to sign in again when
	/// posting arrives. `follow` is still required by older servers.
	public static let scopes = ["read", "write", "follow", "push"]

	public var server = ""
	public private(set) var step = Step.idle

	private let accounts: AccountStore
	private let transport: any HTTPTransport
	private let userAgent: String?
	private let sha256: @Sendable (Data) -> Data
	private let website: URL?

	public init(accounts: AccountStore, transport: any HTTPTransport, userAgent: String?, website: URL? = nil, sha256: @escaping @Sendable (Data) -> Data) {
		self.accounts = accounts
		self.transport = transport
		self.userAgent = userAgent
		self.website = website
		self.sha256 = sha256
	}

	/// Returns the account on success. On failure `step` holds the reason;
	/// when the person closed the sign-in page it simply goes back to idle.
	@discardableResult
	public func signIn(addingAnotherAccount: Bool = false, authenticate: Authenticate) async -> SignedInAccount? {
		guard !step.isWorking else { return nil }
		let serverURL: URL
		do {
			serverURL = try ServerAddress.parse(server)
		} catch {
			step = .failed(error.message)
			return nil
		}

		step = .contactingServer
		let anonymous = MastodonClient(instance: serverURL, userAgent: userAgent, transport: transport)
		do {
			let app = try await registeredApp(on: serverURL, client: anonymous)
			let request = anonymous.authorizationRequest(
				app: app,
				redirectURI: Self.redirectURI,
				scopes: Self.scopes,
				pkce: PKCE(sha256: sha256),
				forceLogin: addingAnotherAccount
			)

			step = .waitingForBrowser
			let callback = try await authenticate(request.url, Self.callbackScheme)
			let code = try AuthorizationCallback.code(from: callback, for: request)

			step = .finishing
			let token: AccessToken
			do {
				token = try await anonymous.accessToken(app: app, code: code, request: request)
			} catch {
				// The server may have forgotten our registration; register
				// again next time.
				try? accounts.saveRegisteredApp(nil, for: serverURL)
				throw error
			}
			let client = MastodonClient(instance: serverURL, accessToken: token.accessToken, userAgent: userAgent, transport: transport)
			let me = try await client.verifyCredentials()
			let account = SignedInAccount(
				server: serverURL,
				accountID: me.id,
				username: me.username,
				displayName: me.displayName,
				app: app,
				accessToken: token.accessToken
			)
			try accounts.add(account)
			step = .idle
			server = ""
			return account
		} catch is CancellationError {
			step = .idle
		} catch let error as MastodonError {
			step = .failed(Self.message(for: error))
		} catch {
			step = .failed("Your login couldn't be saved on this device. Try again.")
		}
		return nil
	}

	private func registeredApp(on server: URL, client: MastodonClient) async throws -> RegisteredApp {
		if let app = accounts.registeredApp(for: server) {
			return app
		}
		let app = try await client.registerApp(
			name: AppInfo.displayName,
			redirectURI: Self.redirectURI,
			scopes: Self.scopes,
			website: website
		)
		try accounts.saveRegisteredApp(app, for: server)
		return app
	}

	static func message(for error: MastodonError) -> String {
		switch error {
		case .notFound:
			// Registering is the first call, so this means it isn't Mastodon.
			"That server doesn't seem to run Mastodon or a compatible service."
		default:
			error.message
		}
	}

	/// Signs out of an account: the token stops working on the server, and
	/// the device forgets it even when the server can't be reached.
	public static func signOut(_ account: SignedInAccount, from accounts: AccountStore, transport: any HTTPTransport, userAgent: String?) async throws {
		let client = account.client(transport: transport, userAgent: userAgent)
		try? await client.revoke(token: account.accessToken, app: account.app)
		try accounts.remove(account.id)
	}
}
