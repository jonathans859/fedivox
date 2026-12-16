import ClientModel
import CryptoKit
import Foundation
import MastodonAPI
import Network
import Observation
import WebPush

/// Everything app-wide, built once by `AppDelegate`. The only place that
/// creates the Keychain store and the network transport.
@MainActor
@Observable
final class AppServices {
	let accounts: AccountStore
	let settings: AppSettings
	/// How posts read: the text options and templates.
	let appearance = PostAppearance()
	/// Filters kept on this device only.
	let localFilters = LocalFilters()
	/// Set while Settings records a shortcut.
	let shortcutRecording = ShortcutRecording()
	/// The sounds and vibrations for the person's own actions.
	@ObservationIgnored let feedback: Feedback
	let signIn: SignInModel
	@ObservationIgnored let transport: any HTTPTransport
	@ObservationIgnored let userAgent: String
	/// "Fedivox 0.1.0 (21)", for testers to tell builds apart.
	@ObservationIgnored let versionDescription: String
	/// Whether there's a network path, so failed screens can retry when the
	/// connection comes back.
	private(set) var isOnline = true
	@ObservationIgnored private let pathMonitor = NWPathMonitor()
	@ObservationIgnored private var interactionStores: [String: Interactions] = [:]
	@ObservationIgnored private var layouts: [String: TimelineLayout] = [:]
	@ObservationIgnored private var pushModels: [String: PushModel] = [:]
	@ObservationIgnored private var liveModels: [String: LiveUpdates] = [:]
	/// Demo mode answers from fixtures; it has no server to stream from.
	@ObservationIgnored private let isDemo: Bool
	@ObservationIgnored let pushRegistrar = PushRegistrar()
	/// The sound per kind of push notification, shared by every login.
	@ObservationIgnored let notificationSounds = NotificationSounds()
	/// A tab to open, set when a notification is opened.
	var pendingTab: String?

	init() {
		let settings = AppSettings()
		self.settings = settings
		self.feedback = Feedback(settings: settings)
		let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
		let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
		let userAgent = "\(AppInfo.displayName)/\(version) (iOS)"
		self.versionDescription = "\(AppInfo.displayName) \(version) (\(build))"
		var network: any HTTPTransport = URLSessionTransport()
		var secrets: any SecretStore = KeychainStore(service: Bundle.main.bundleIdentifier ?? "com.jonathan859.fedivox")
		#if DEBUG
		let demo = DemoMode.current
		if demo != nil {
			network = DemoTransport()
			secrets = DemoSecretStore()
		}
		#endif
		let accounts = AccountStore(secrets: secrets)
		#if DEBUG
		isDemo = demo != nil
		#else
		isDemo = false
		#endif
		#if DEBUG
		if demo == .signedIn {
			try? accounts.add(DemoMode.account)
		}
		#endif
		// A rejected login anywhere sends that account to sign in again.
		let transport = LoginWatchingTransport(network) { token in
			Task { @MainActor in accounts.loginRejected(accessToken: token) }
		}
		self.userAgent = userAgent
		self.transport = transport
		self.accounts = accounts
		self.signIn = SignInModel(
			accounts: accounts,
			transport: transport,
			userAgent: userAgent,
			sha256: { Data(SHA256.hash(data: $0)) }
		)
		pathMonitor.pathUpdateHandler = { [weak self] path in
			let online = path.status == .satisfied
			Task { @MainActor in
				if self?.isOnline != online {
					self?.isOnline = online
				}
			}
		}
		pathMonitor.start(queue: DispatchQueue(label: "Network path"))
	}

	/// The account's favourites, boosts and bookmarks, one store per account
	/// for every screen.
	func interactions(for account: SignedInAccount) -> Interactions {
		if let store = interactionStores[account.id] {
			return store
		}
		let store = Interactions(client: account.client(transport: transport, userAgent: userAgent))
		interactionStores[account.id] = store
		return store
	}

	/// The account's live updates: one streaming connection for every
	/// screen. Nil in demo mode.
	func live(for account: SignedInAccount) -> LiveUpdates? {
		guard !isDemo else { return nil }
		if let live = liveModels[account.id] {
			return live
		}
		let live = LiveUpdates(
			client: account.client(transport: transport, userAgent: userAgent),
			transport: URLSessionWebSocketTransport()
		)
		liveModels[account.id] = live
		return live
	}

	/// The account's timelines in the person's order, and which have tabs.
	func layout(for account: SignedInAccount) -> TimelineLayout {
		if let layout = layouts[account.id] {
			return layout
		}
		let layout = TimelineLayout(accountID: account.id)
		layouts[account.id] = layout
		return layout
	}

	/// The account's push notification settings. Pushes go through the
	/// relay to this app's bundle id, to Apple's test servers in debug
	/// builds.
	func push(for account: SignedInAccount) -> PushModel {
		if let model = pushModels[account.id] {
			return model
		}
		let client = account.client(transport: transport, userAgent: userAgent)
		let registrar = pushRegistrar
		let accountID = account.id
		#if DEBUG
		let production = false
		#else
		let production = true
		#endif
		let endpoint = PushEndpoint(
			relay: Self.pushRelay,
			topic: Bundle.main.bundleIdentifier ?? "com.jonathan859.fedivox",
			production: production
		)
		let model = PushModel(endpoint: endpoint, services: PushModel.Services(
			current: { try await client.pushSubscription() },
			subscribe: { try await client.subscribePush($0) },
			update: { try await client.updatePush(alerts: $0, policy: $1) },
			unsubscribe: { try await client.unsubscribePush() },
			deviceToken: { try await registrar.deviceToken() },
			makeKeys: { id in
				let keys = WebPushKeys.generate()
				try PushKeychain.save(keys, for: id)
				UserDefaults.standard.set(accountID, forKey: Self.pushAccountKey(id))
				return (keys.publicKey, keys.authSecret)
			},
			removeKeys: { id in
				PushKeychain.remove(id)
				UserDefaults.standard.removeObject(forKey: Self.pushAccountKey(id))
			},
			hasKeys: { PushKeychain.keys(for: $0) != nil }
		))
		pushModels[account.id] = model
		return model
	}

	/// The account a push subscription belongs to, for acting on its
	/// notifications; the current account when it isn't known.
	func account(forPushSubscription id: String?) -> SignedInAccount? {
		let accountID = id.flatMap { UserDefaults.standard.string(forKey: Self.pushAccountKey($0)) }
		return accounts.accounts.first { $0.id == accountID } ?? accounts.current
	}

	private nonisolated static func pushAccountKey(_ subscriptionID: String) -> String {
		"push.account.\(subscriptionID)"
	}

	/// The relay that forwards pushes to Apple (jonathans859/webpush-apns-relay).
	private static let pushRelay = URL(string: "https://push.jonathan859.com") ?? URL(filePath: "/")

	func signOut(_ account: SignedInAccount) async throws {
		// Signing out ends the subscription on the server too; this also
		// removes its keys here.
		if let push = pushModels[account.id], push.phase == .on {
			await push.setOn(false)
		}
		try await SignInModel.signOut(account, from: accounts, transport: transport, userAgent: userAgent)
	}
}
