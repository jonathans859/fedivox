import ClientModel
import CryptoKit
import Foundation
import MastodonAPI
import Observation

/// Everything app-wide, built once by `MainApp`. The only place that creates
/// the Keychain store and the network transport.
@MainActor
@Observable
final class AppServices {
	let accounts: AccountStore
	let signIn: SignInModel
	@ObservationIgnored let transport: any HTTPTransport
	@ObservationIgnored let userAgent: String
	/// "Fedivox 0.1.0 (21)", for testers to tell builds apart.
	@ObservationIgnored let versionDescription: String

	init() {
		let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
		let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
		let userAgent = "\(AppInfo.displayName)/\(version) (iOS)"
		self.versionDescription = "\(AppInfo.displayName) \(version) (\(build))"
		let transport = URLSessionTransport()
		let accounts = AccountStore(secrets: KeychainStore(service: Bundle.main.bundleIdentifier ?? "com.jonathan859.fedivox"))
		self.userAgent = userAgent
		self.transport = transport
		self.accounts = accounts
		self.signIn = SignInModel(
			accounts: accounts,
			transport: transport,
			userAgent: userAgent,
			sha256: { Data(SHA256.hash(data: $0)) }
		)
	}

	func signOut(_ account: SignedInAccount) async throws {
		try await SignInModel.signOut(account, from: accounts, transport: transport, userAgent: userAgent)
	}
}
