import Foundation
import MastodonAPI
import Observation

/// Everything a profile shows, as text ready to show and read.
public struct ProfileDetail: Sendable, Hashable {
	public var name: String
	/// The full handle, like alice@example.social, even on your own server.
	public var handle: String
	/// "This account is a bot.", "This account requires follow approval."
	public var notes: [String]
	/// The bio, one entry per paragraph, each with its links.
	public var bio: [PostText]
	public var fields: [Field]
	public var posts: Int
	public var following: Int
	public var followers: Int
	/// "Joined Dec 15, 2026."
	public var joined: String
	/// "Last post Dec 14.", when known.
	public var lastPost: String?
	public var url: URL?
	public var picture: URL?
	public var header: URL?
	/// "Profile picture: A cat in a hat." or "Profile picture, no description."
	public var pictureLabel: String
	/// "Header picture: A beach at dusk." or "Header picture, no description."
	public var headerLabel: String
	public var initial: String

	public struct Field: Sendable, Hashable {
		public var name: String
		public var value: String
		/// Set when the value is a link, which opens it.
		public var url: URL?
		/// The server confirmed the linked page links back to this profile.
		public var verified: Bool
		/// "Website: example.com, verified."
		public var spoken: String
	}

	/// `server` completes handles of accounts on your own server.
	public init(account: Account, server: String?, in environment: TextEnvironment) {
		let settings = environment.settings
		name = SpokenText.name(of: account, settings: settings)
		if account.acct.contains("@") {
			handle = account.acct
		} else if let server {
			handle = "\(account.acct)@\(server)"
		} else {
			handle = account.acct
		}

		notes = []
		if let moved = account.moved?.value {
			notes.append("This account has moved to @\(moved.acct).")
		}
		if account.group == true {
			notes.append("This account is a group.")
		}
		if account.bot {
			notes.append("This account is a bot.")
		}
		if account.locked {
			notes.append("This account requires follow approval.")
		}

		bio = PostText(html: account.note).paragraphs
		fields = account.fields.map { field in
			let value = PostText(html: field.value)
			let text = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
			let verified = field.verifiedAt != nil
			return Field(
				name: field.name,
				value: text,
				url: value.links.first(where: { $0.kind == .web })?.url,
				verified: verified,
				spoken: SpokenText.sentence("\(field.name): \(text)\(verified ? ", verified" : "")")
			)
		}

		posts = account.statusesCount
		following = account.followingCount
		followers = account.followersCount
		joined = "Joined \(SpokenText.day(account.createdAt, in: environment))."
		lastPost = account.lastStatusAt.map { "Last post \(SpokenText.day($0, in: environment))." }
		url = account.url
		picture = account.pictureURL
		header = account.headerURL
		pictureLabel = Self.label("Profile picture", description: account.avatarDescription)
		headerLabel = Self.label("Header picture", description: account.headerDescription)
		initial = name.first.map { String($0).uppercased() } ?? "?"
	}

	/// The picture's description as its owner wrote it, as a sentence.
	static func label(_ kind: String, description: String?) -> String {
		let text = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return "\(kind), no description." }
		let ends = text.last.map { ".!?".contains($0) } ?? false
		return "\(kind): \(text)\(ends ? "" : ".")"
	}
}

/// A profile: the account, fetched fresh, its featured hashtags and posts.
@MainActor
@Observable
public final class ProfileModel {
	public enum Phase: Equatable, Sendable {
		case loading
		case loaded
		/// The message is a sentence.
		case failed(String)
	}

	public let target: ProfileTarget
	/// What's known so far: the copy passed in, then your server's.
	public private(set) var account: Account?
	public private(set) var phase: Phase
	public private(set) var featuredTags: [FeaturedTag] = []
	/// Their posts, as `filter` picks them, once the account's id on your
	/// server is known.
	public private(set) var posts: TimelineModel?
	/// Which posts are listed. Changing it reloads them.
	public private(set) var filter = PostFilter()
	/// The account's id on your server, once your server's copy arrived.
	public private(set) var freshAccountID: String?
	/// Why their posts can't be shown, as a sentence.
	public private(set) var postsProblem: String?

	private let services: Services

	/// How the model reaches the server, so tests can stand in for it.
	public struct Services: Sendable {
		public var account: @Sendable (String) async throws -> Account
		/// Finds an account by its full handle and returns your server's copy.
		public var resolve: @Sendable (String) async throws -> Account
		public var featuredTags: @Sendable (String) async throws -> [FeaturedTag]
		public var posts: @Sendable (String, PostFilter) -> TimelineSource

		public init(
			account: @escaping @Sendable (String) async throws -> Account,
			resolve: @escaping @Sendable (String) async throws -> Account,
			featuredTags: @escaping @Sendable (String) async throws -> [FeaturedTag],
			posts: @escaping @Sendable (String, PostFilter) -> TimelineSource
		) {
			self.account = account
			self.resolve = resolve
			self.featuredTags = featuredTags
			self.posts = posts
		}

		public static func live(_ client: MastodonClient) -> Services {
			Services(
				account: { try await client.account(id: $0) },
				resolve: { acct in
					if let known = try? await client.lookupAccount(acct: acct) {
						return known
					}
					let found = try await client.searchAccounts(acct, resolve: true)
					guard let match = found.first(where: { $0.acct.caseInsensitiveCompare(acct) == .orderedSame }) ?? found.first else {
						throw MastodonError.notFound
					}
					return match
				},
				featuredTags: { try await client.featuredTags(accountID: $0) },
				posts: { .account(client, id: $0, filter: $1) }
			)
		}
	}

	public init(target: ProfileTarget, services: Services) {
		self.target = target
		self.services = services
		account = target.account
		phase = target.account == nil ? .loading : .loaded
	}

	public convenience init(target: ProfileTarget, client: MastodonClient) {
		self.init(target: target, services: .live(client))
	}

	/// Fetches the account from your server, then its featured hashtags and
	/// first posts.
	public func load() async {
		postsProblem = nil
		let fresh: Account
		do {
			if let id = target.id {
				fresh = try await services.account(id)
			} else {
				fresh = try await services.resolve(target.acct)
			}
		} catch {
			// With a copy, the profile still shows; only a profile with
			// nothing to show fails.
			if account == nil {
				phase = .failed(TimelineModel.message(for: error, loading: "the profile"))
			} else {
				postsProblem = TimelineModel.message(for: error, loading: "their posts")
			}
			return
		}
		account = fresh
		freshAccountID = fresh.id
		phase = .loaded
		let timeline = posts ?? TimelineModel(source: services.posts(fresh.id, filter))
		posts = timeline
		async let tags = try? services.featuredTags(fresh.id)
		await timeline.loadIfNeeded()
		featuredTags = await tags ?? []
	}

	/// Shows the account as it is after an edit.
	public func show(_ account: Account) {
		self.account = account
		phase = .loaded
	}

	/// Lists other posts: the list starts over with the newest that match.
	public func setFilter(_ filter: PostFilter) async {
		guard filter != self.filter else { return }
		self.filter = filter
		guard let id = account?.id, posts != nil else { return }
		let timeline = TimelineModel(source: services.posts(id, filter))
		posts = timeline
		await timeline.loadIfNeeded()
	}
}

/// A list of people, like who boosted or favourited a post, loaded page by page.
@MainActor
@Observable
public final class AccountListModel {
	public private(set) var accounts: [Account] = []
	public private(set) var phase: TimelineModel.Phase = .initial
	public private(set) var isLoadingMore = false
	/// Why the next page failed, as a sentence.
	public private(set) var moreProblem: String?
	public var hasMore: Bool { next != nil }

	private var next: PageCursor<Account>?
	private let first: @Sendable () async throws -> FirstPage
	private let page: @Sendable (PageCursor<Account>) async throws -> Page<Account>

	/// What an empty list says, as a sentence.
	public let emptyMessage: String

	/// Which other server the list came from, if not yours: its accounts'
	/// ids only mean something there.
	private var listServer: String?

	/// The first page, and which other server sent it (nil for yours).
	public struct FirstPage: Sendable {
		public var page: Page<Account>
		public var server: String?

		public init(page: Page<Account>, server: String?) {
			self.page = page
			self.server = server
		}
	}

	public init(
		first: @escaping @Sendable () async throws -> FirstPage,
		page: @escaping @Sendable (PageCursor<Account>) async throws -> Page<Account>,
		emptyMessage: String = "Nobody here yet."
	) {
		self.first = first
		self.page = page
		self.emptyMessage = emptyMessage
	}

	/// Takes someone off the list, after unmuting or unblocking them.
	public func remove(_ account: Account) {
		accounts.removeAll { $0.id == account.id }
	}

	/// The people you muted or blocked, with what undoes it.
	public static func hidden(_ kind: AccountAction, client: MastodonClient) -> AccountListModel {
		AccountListModel(
			first: {
				let page = kind == .unblock ? try await client.blockedAccounts(limit: 80) : try await client.mutedAccounts(limit: 80)
				return FirstPage(page: page, server: nil)
			},
			page: { try await client.page($0) },
			emptyMessage: kind == .unblock ? "You haven't blocked anyone." : "You haven't muted anyone."
		)
	}

	/// The people asking to follow you.
	public static func followRequests(client: MastodonClient) -> AccountListModel {
		AccountListModel(
			first: { FirstPage(page: try await client.followRequests(limit: 80), server: nil) },
			page: { try await client.page($0) },
			emptyMessage: "No one is waiting for you to accept them."
		)
	}

	/// How to open someone's profile from this list.
	public func target(for account: Account) -> ProfileTarget {
		if let listServer {
			return .remote(account, server: listServer)
		}
		return .local(account)
	}

	public enum Reaction: Sendable {
		case boosts, favourites
	}

	/// Who boosted or favourited a post. A post from another server is read
	/// from that server, which knows everyone; yours only knows those it
	/// saw. When that server refuses, yours answers.
	public static func reaction(_ reaction: Reaction, to status: Status, client: MastodonClient) -> AccountListModel {
		let local = status.displayed.id
		@Sendable func list(_ client: MastodonClient, _ id: String) async throws -> Page<Account> {
			switch reaction {
			case .boosts: try await client.rebloggedBy(statusID: id, limit: 80)
			case .favourites: try await client.favouritedBy(statusID: id, limit: 80)
			}
		}
		let origin = OriginPost(uri: status.displayed.uri, localServer: client.instance)
		let remote = origin.map { client.anonymous(at: $0.server) }
		return AccountListModel(
			first: {
				if let origin, let remote, let page = try? await list(remote, origin.id) {
					return FirstPage(page: page, server: origin.server.host)
				}
				return FirstPage(page: try await list(client, local), server: nil)
			},
			page: { cursor in
				if let remote, cursor.url.host == remote.instance.host {
					return try await remote.page(cursor)
				}
				return try await client.page(cursor)
			},
			emptyMessage: emptyMessage(reaction, count: reaction == .boosts ? status.displayed.reblogsCount : status.displayed.favouritesCount)
		)
	}

	/// Who follows an account, or whom it follows. Someone on another server
	/// is read from there, which knows everyone; yours only knows those it
	/// saw. When that server refuses or sends nothing, yours answers.
	public static func follows(_ list: FollowList, of account: Account, client: MastodonClient) -> AccountListModel {
		@Sendable func read(_ client: MastodonClient, _ id: String) async throws -> Page<Account> {
			switch list {
			case .followers: try await client.followers(accountID: id, limit: 80)
			case .following: try await client.following(accountID: id, limit: 80)
			}
		}
		let localID = account.id
		let remote: MastodonClient? = {
			guard account.acct.contains("@"), let host = account.url?.host, let server = URL(string: "https://\(host)") else { return nil }
			return client.anonymous(at: server)
		}()
		let username = account.username
		let count = list == .followers ? account.followersCount : account.followingCount
		return AccountListModel(
			first: {
				if let remote, let there = try? await remote.lookupAccount(acct: username),
					let page = try? await read(remote, there.id), !page.items.isEmpty {
					return FirstPage(page: page, server: remote.instance.host)
				}
				return FirstPage(page: try await read(client, localID), server: nil)
			},
			page: { cursor in
				if let remote, cursor.url.host == remote.instance.host {
					return try await remote.page(cursor)
				}
				return try await client.page(cursor)
			},
			emptyMessage: emptyMessage(list, count: count)
		)
	}

	public enum FollowList: Sendable, Hashable {
		case followers, following
	}

	/// "No one follows this account yet.", or, when the count says otherwise,
	/// that the list is hidden.
	static func emptyMessage(_ list: FollowList, count: Int) -> String {
		if count > 0 {
			return "This list is hidden, or your server can't see it."
		}
		switch list {
		case .followers: return "No one follows this account yet."
		case .following: return "This account doesn't follow anyone yet."
		}
	}

	/// "No one has boosted this post yet.", or, when the count says someone
	/// has, that the server can't say who.
	static func emptyMessage(_ reaction: Reaction, count: Int) -> String {
		let verb = reaction == .boosts ? "boosted" : "favourited"
		if count > 0 {
			return "Your server can't see who \(verb) this post."
		}
		return "No one has \(verb) this post yet."
	}

	public func loadIfNeeded() async {
		switch phase {
		case .initial, .failed: break
		default: return
		}
		phase = .loading
		do {
			let result = try await first()
			accounts = result.page.items
			next = result.page.next
			listServer = result.server
			phase = .loaded
		} catch {
			phase = .failed(TimelineModel.message(for: error, loading: "the list"))
		}
	}

	public func loadMore() async {
		guard let cursor = next, !isLoadingMore, phase == .loaded else { return }
		isLoadingMore = true
		moreProblem = nil
		defer { isLoadingMore = false }
		do {
			let result = try await page(cursor)
			let known = Set(accounts.map(\.id))
			accounts += result.items.filter { !known.contains($0.id) }
			next = result.next
		} catch {
			moreProblem = TimelineModel.message(for: error, loading: "more people")
		}
	}

	/// "Alice Example, alice@example.social".
	public func label(for account: Account, settings: TextSettings) -> String {
		let name = Self.name(for: account, settings: settings)
		let handle = target(for: account).acct
		return name == handle ? name : "\(name), \(handle)"
	}

	/// The name as the settings say to show it.
	public static func name(for account: Account, settings: TextSettings) -> String {
		SpokenText.name(of: account, settings: settings)
	}
}
