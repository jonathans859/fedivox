import Foundation
import MastodonAPI
import Observation

/// Somewhere safe for secrets. The app stores them in the Keychain; tests use
/// memory. Passing `nil` deletes.
public protocol SecretStore: Sendable {
	func data(for key: String) throws -> Data?
	func setData(_ data: Data?, for key: String) throws
}

/// An account this device is signed in to, with what it needs to talk to the
/// server. Holds the access token, so it's only ever kept in a `SecretStore`.
public struct SignedInAccount: Codable, Sendable, Hashable, Identifiable, CustomStringConvertible, CustomDebugStringConvertible {
	public var server: URL
	public var accountID: String
	public var username: String
	public var displayName: String
	public var app: RegisteredApp
	public var accessToken: String

	public init(server: URL, accountID: String, username: String, displayName: String, app: RegisteredApp, accessToken: String) {
		self.server = server
		self.accountID = accountID
		self.username = username
		self.displayName = displayName
		self.app = app
		self.accessToken = accessToken
	}

	/// Stable across sign-ins, unlike the token.
	public var id: String { "\(accountID)@\(server.absoluteString)" }

	/// "alice@example.social".
	public var handle: String { "\(username)@\(server.host ?? server.absoluteString)" }

	public func client(transport: any HTTPTransport, userAgent: String?) -> MastodonClient {
		MastodonClient(instance: server, accessToken: accessToken, userAgent: userAgent, transport: transport)
	}

	/// Only the handle, so printing an account in a log or a test failure
	/// never shows the token.
	public var description: String { handle }
	public var debugDescription: String { handle }
}

/// The signed-in accounts and which one is in use, kept in a `SecretStore`
/// together with each server's app registration.
@MainActor
@Observable
public final class AccountStore {
	public private(set) var accounts: [SignedInAccount] = []
	public private(set) var currentID: String?
	/// Set when saved accounts couldn't be read, as a sentence.
	public private(set) var loadProblem: String?
	/// Accounts whose server rejected the login (revoked, expired, or the
	/// account is gone). They need a new sign-in. Not saved: the next
	/// launch finds out again with its first request.
	public private(set) var rejectedIDs: Set<String> = []

	@ObservationIgnored private var apps: [String: RegisteredApp] = [:]
	@ObservationIgnored private let secrets: any SecretStore
	static let key = "accounts"

	private struct Saved: Codable {
		var accounts: [SignedInAccount]
		var currentID: String?
		var apps: [String: RegisteredApp]
	}

	public init(secrets: any SecretStore) {
		self.secrets = secrets
		do {
			if let data = try secrets.data(for: Self.key) {
				let saved = try JSONDecoder().decode(Saved.self, from: data)
				accounts = saved.accounts
				currentID = saved.currentID ?? saved.accounts.first?.id
				apps = saved.apps
			}
		} catch {
			loadProblem = "Your saved accounts couldn't be read. Sign in again."
		}
	}

	public var current: SignedInAccount? {
		accounts.first { $0.id == currentID }
	}

	/// The app registration for a server, from an earlier sign-in.
	public func registeredApp(for server: URL) -> RegisteredApp? {
		apps[server.absoluteString]
	}

	public func saveRegisteredApp(_ app: RegisteredApp?, for server: URL) throws {
		apps[server.absoluteString] = app
		try save()
	}

	/// Adds the account, or replaces it when it's signed in again, and makes it
	/// the current one.
	public func add(_ account: SignedInAccount) throws {
		if let index = accounts.firstIndex(where: { $0.id == account.id }) {
			accounts[index] = account
		} else {
			accounts.append(account)
		}
		currentID = account.id
		loadProblem = nil
		rejectedIDs.remove(account.id)
		try save()
	}

	/// Marks the account using this token as needing a new sign-in.
	public func loginRejected(accessToken: String) {
		guard let account = accounts.first(where: { $0.accessToken == accessToken }) else { return }
		rejectedIDs.insert(account.id)
	}

	/// "Your login for alice@example.social is no longer valid. Sign in again."
	public func rejectionMessage(for account: SignedInAccount) -> String {
		"Your login for \(account.handle) is no longer valid. It may have been revoked or expired. Sign in again."
	}

	public func switchTo(_ id: String) throws {
		guard accounts.contains(where: { $0.id == id }) else { return }
		currentID = id
		try save()
	}

	/// Forgets the account on this device. The token is revoked separately.
	public func remove(_ id: String) throws {
		accounts.removeAll { $0.id == id }
		rejectedIDs.remove(id)
		if currentID == id {
			currentID = accounts.first?.id
		}
		try save()
	}

	private func save() throws {
		let saved = Saved(accounts: accounts, currentID: currentID, apps: apps)
		try secrets.setData(JSONEncoder().encode(saved), for: Self.key)
	}
}
