import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

/// Keeps secrets in memory, and can be told to fail.
final class MemorySecretStore: SecretStore, @unchecked Sendable {
	private let lock = NSLock()
	private var items: [String: Data] = [:]
	var failWrites = false

	func data(for key: String) throws -> Data? {
		lock.withLock { items[key] }
	}

	func setData(_ data: Data?, for key: String) throws {
		struct WriteFailed: Error {}
		try lock.withLock {
			if failWrites { throw WriteFailed() }
			items[key] = data
		}
	}
}

@Suite struct ServerAddressTests {
	@Test(arguments: [
		("mastodon.social", "https://mastodon.social"),
		("  Mastodon.Social \n", "https://mastodon.social"),
		("@alice@example.social", "https://example.social"),
		("alice@example.social", "https://example.social"),
		("https://example.social/@alice", "https://example.social"),
		("http://example.social", "https://example.social"),
		("example.social/about", "https://example.social"),
		("social.example.com:8443", "https://social.example.com:8443"),
		("https://example.social?x=1", "https://example.social"),
	])
	func accepts(input: String, expected: String) throws {
		#expect(try ServerAddress.parse(input).absoluteString == expected)
	}

	@Test(arguments: [
		("", ServerAddressError.empty),
		("   ", .empty),
		("@alice@", .missingServer),
		("localhost", .invalid),
		("exa mple.social", .invalid),
		("example.social:99999", .invalid),
		(".social", .invalid),
		("https://", .missingServer),
	])
	func rejects(input: String, expected: ServerAddressError) {
		#expect(throws: expected) { try ServerAddress.parse(input) }
	}

	@Test func messagesAreSentences() {
		for error in [ServerAddressError.empty, .missingServer, .invalid] {
			#expect(error.message.hasSuffix("."))
		}
	}
}

@MainActor
@Suite struct AccountStoreTests {
	private let server = URL(string: "https://example.social")!
	private let app = RegisteredApp(clientID: "id", clientSecret: "secret")

	private func account(_ id: String, token: String = "token") -> SignedInAccount {
		SignedInAccount(server: server, accountID: id, username: "user\(id)", displayName: "User \(id)", app: app, accessToken: token)
	}

	@Test func aRejectedLoginNeedsANewSignIn() throws {
		let store = AccountStore(secrets: MemorySecretStore())
		let first = account("1", token: "one")
		try store.add(first)
		try store.add(account("2", token: "two"))
		store.loginRejected(accessToken: "one")
		store.loginRejected(accessToken: "unknown")
		#expect(store.rejectedIDs == [first.id])
		#expect(store.rejectionMessage(for: first).hasPrefix("Your login for user1@"))
		var renewed = first
		renewed.accessToken = "new"
		try store.add(renewed)
		#expect(store.rejectedIDs.isEmpty)
	}

	@Test func accountsAndAppsSurviveARestart() throws {
		let secrets = MemorySecretStore()
		let store = AccountStore(secrets: secrets)
		try store.saveRegisteredApp(app, for: server)
		try store.add(account("1"))
		try store.add(account("2"))

		let reloaded = AccountStore(secrets: secrets)
		#expect(reloaded.accounts.map(\.id) == store.accounts.map(\.id))
		#expect(reloaded.current?.accountID == "2")
		#expect(reloaded.registeredApp(for: server) == app)
		#expect(reloaded.loadProblem == nil)
	}

	@Test func signingInAgainReplacesTheAccount() throws {
		let store = AccountStore(secrets: MemorySecretStore())
		try store.add(account("1", token: "old"))
		try store.add(account("1", token: "new"))
		#expect(store.accounts.count == 1)
		#expect(store.current?.accessToken == "new")
	}

	@Test func removingTheCurrentAccountPicksAnother() throws {
		let store = AccountStore(secrets: MemorySecretStore())
		try store.add(account("1"))
		try store.add(account("2"))
		try store.switchTo(store.accounts[0].id)
		try store.remove(store.accounts[0].id)
		#expect(store.current?.accountID == "2")
		try store.remove(store.accounts[0].id)
		#expect(store.current == nil)
	}

	@Test func unreadableSavedDataIsReportedNotFatal() throws {
		let secrets = MemorySecretStore()
		try secrets.setData(Data("not json".utf8), for: AccountStore.key)
		let store = AccountStore(secrets: secrets)
		#expect(store.accounts.isEmpty)
		#expect(store.loadProblem == "Your saved accounts couldn't be read. Sign in again.")
	}

	@Test func printingAnAccountNeverShowsTheToken() {
		let text = "\(account("1", token: "s3cret-token"))" + String(reflecting: account("1", token: "s3cret-token"))
		#expect(!text.contains("s3cret"))
		#expect(text.contains("user1@example.social"))
	}
}

@MainActor
@Suite struct SignInModelTests {
	private static let accountJSON = #"""
		{"id":"42","username":"alice","acct":"alice","display_name":"Alice","locked":false,"bot":false,
		"created_at":"2024-01-01T00:00:00.000Z","note":"","url":"https://example.social/@alice","avatar":"","avatar_static":"",
		"header":"","header_static":"","followers_count":0,"following_count":0,"statuses_count":0,"emojis":[],"fields":[]}
		"""#

	private func makeModel(transport: FakeTransport, secrets: MemorySecretStore = MemorySecretStore()) -> (SignInModel, AccountStore) {
		let accounts = AccountStore(secrets: secrets)
		let model = SignInModel(accounts: accounts, transport: transport, userAgent: "Test", sha256: { _ in Data(repeating: 1, count: 32) })
		return (model, accounts)
	}

	private func serverThatSignsIn() async -> FakeTransport {
		let transport = FakeTransport()
		await transport.respond(to: .post, "/api/v1/apps", json: #"{"client_id":"cid","client_secret":"csecret","name":"Fedivox"}"#)
		await transport.respond(to: .post, "/oauth/token", json: #"{"access_token":"tok","token_type":"Bearer","scope":"read write follow push","created_at":1700000000}"#)
		await transport.respond(to: .get, "/api/v1/accounts/verify_credentials", json: Self.accountJSON)
		return transport
	}

	/// Plays the browser: approves and redirects back with the state it got.
	private let approve: SignInModel.Authenticate = { url, scheme in
		#expect(scheme == "fedivox")
		let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
		let state = items.first { $0.name == "state" }?.value ?? ""
		return URL(string: "fedivox://oauth?code=thecode&state=\(state)")!
	}

	@Test func signsInAndSavesTheAccount() async throws {
		let transport = await serverThatSignsIn()
		let (model, accounts) = makeModel(transport: transport)
		model.server = "@alice@Example.Social"
		var pageURL: URL?
		let account = await model.signIn { url, scheme in
			pageURL = url
			return try await approve(url, scheme)
		}

		#expect(account?.handle == "alice@example.social")
		#expect(accounts.current?.accessToken == "tok")
		#expect(accounts.registeredApp(for: URL(string: "https://example.social")!)?.clientID == "cid")
		#expect(model.step == .idle)
		#expect(model.server == "")

		let query = URLComponents(url: try #require(pageURL), resolvingAgainstBaseURL: false)?.queryItems ?? []
		#expect(pageURL?.host == "example.social")
		#expect(query.first { $0.name == "redirect_uri" }?.value == "fedivox://oauth")
		#expect(query.first { $0.name == "scope" }?.value == "read write follow push")
		#expect(query.first { $0.name == "code_challenge_method" }?.value == "S256")
		#expect(query.contains { $0.name == "force_login" } == false)

		let token = await transport.requests.first { $0.url.path == "/oauth/token" }
		let body = String(decoding: token?.body ?? Data(), as: UTF8.self)
		#expect(body.contains("code=thecode") && body.contains("code_verifier="))
	}

	@Test func theAppIsRegisteredOncePerServer() async throws {
		let transport = await serverThatSignsIn()
		let (model, _) = makeModel(transport: transport)
		model.server = "example.social"
		await model.signIn(authenticate: approve)
		model.server = "example.social"
		await model.signIn(addingAnotherAccount: true, authenticate: approve)
		let registrations = await transport.requests.filter { $0.url.path == "/api/v1/apps" }
		#expect(registrations.count == 1)
	}

	@Test func addingAnotherAccountForcesTheLoginForm() async throws {
		let (model, _) = makeModel(transport: await serverThatSignsIn())
		model.server = "example.social"
		var pageURL: URL?
		await model.signIn(addingAnotherAccount: true) { url, scheme in
			pageURL = url
			return try await approve(url, scheme)
		}
		#expect(pageURL?.query?.contains("force_login=true") == true)
	}

	@Test func closingThePageIsNotAnError() async {
		let (model, accounts) = makeModel(transport: await serverThatSignsIn())
		model.server = "example.social"
		let account = await model.signIn { _, _ in throw CancellationError() }
		#expect(account == nil)
		#expect(model.step == .idle)
		#expect(model.server == "example.social")
		#expect(accounts.current == nil)
	}

	@Test func denyingAccessIsExplained() async {
		let (model, _) = makeModel(transport: await serverThatSignsIn())
		model.server = "example.social"
		await model.signIn { _, _ in URL(string: "fedivox://oauth?error=access_denied")! }
		#expect(model.step == .failed("You didn't allow access, so you're not signed in."))
	}

	@Test func aCallbackWithTheWrongStateIsRejected() async {
		let (model, accounts) = makeModel(transport: await serverThatSignsIn())
		model.server = "example.social"
		await model.signIn { _, _ in URL(string: "fedivox://oauth?code=x&state=forged")! }
		#expect(model.step == .failed("Signing in failed. Try again."))
		#expect(accounts.current == nil)
	}

	@Test func aServerWithoutMastodonIsNamedAsSuch() async {
		let (model, _) = makeModel(transport: FakeTransport())
		model.server = "example.com"
		await model.signIn(authenticate: approve)
		#expect(model.step == .failed("That server doesn't seem to run Mastodon or a compatible service."))
	}

	@Test func badInputNeverTouchesTheNetwork() async {
		let transport = FakeTransport()
		let (model, _) = makeModel(transport: transport)
		model.server = "not a server"
		await model.signIn(authenticate: approve)
		#expect(model.step == .failed(ServerAddressError.invalid.message))
		#expect(await transport.requests.isEmpty)
	}

	@Test func offlineIsSaidPlainly() async {
		let transport = FakeTransport()
		await transport.fail(.post, "/api/v1/apps", with: .offline)
		let (model, _) = makeModel(transport: transport)
		model.server = "example.social"
		await model.signIn(authenticate: approve)
		#expect(model.step == .failed(MastodonError.offline.message))
	}

	@Test func aFailedTokenExchangeForgetsTheRegistration() async {
		let transport = await serverThatSignsIn()
		await transport.respond(to: .post, "/oauth/token", json: #"{"error":"invalid_client","error_description":"Client authentication failed"}"#, status: 401)
		let (model, accounts) = makeModel(transport: transport)
		model.server = "example.social"
		await model.signIn(authenticate: approve)
		#expect(model.step.message?.isEmpty == false)
		#expect(accounts.registeredApp(for: URL(string: "https://example.social")!) == nil)
	}

	@Test func aKeychainFailureIsExplained() async {
		let secrets = MemorySecretStore()
		secrets.failWrites = true
		let (model, _) = makeModel(transport: await serverThatSignsIn(), secrets: secrets)
		model.server = "example.social"
		await model.signIn(authenticate: approve)
		#expect(model.step == .failed("Your login couldn't be saved on this device. Try again."))
	}

	@Test func signingOutRevokesAndForgetsEvenOffline() async throws {
		let transport = await serverThatSignsIn()
		let (model, accounts) = makeModel(transport: transport)
		model.server = "example.social"
		let account = try #require(await model.signIn(authenticate: approve))
		await transport.fail(.post, "/oauth/revoke", with: .offline)
		try await SignInModel.signOut(account, from: accounts, transport: transport, userAgent: nil)
		#expect(accounts.accounts.isEmpty)
		#expect(await transport.requests.contains { $0.url.path == "/oauth/revoke" })
	}
}
