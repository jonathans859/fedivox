import Foundation
import MastodonAPI
import Observation

/// Everything a profile shows, as text ready to read.
public struct ProfileDetail: Sendable, Hashable {
	public var name: String
	/// The full handle, like alice@example.social, even on your own server.
	public var handle: String
	/// "Bot.", "Approves followers by hand.", "Moved to bob@example.social."
	public var notes: [String]
	/// The bio, one entry per paragraph.
	public var bio: [String]
	/// "Website: example.com, verified."
	public var fields: [String]
	/// Links, mentions and hashtags in the bio and fields.
	public var links: [PostText.Link]
	/// "120 posts, 30 following, 40 followers."
	public var counts: String
	/// "Joined Dec 15, 2026. Last posted Dec 14."
	public var dates: String
	public var url: URL?

	/// `server` completes handles of accounts on your own server.
	public init(account: Account, server: String?, in environment: TextEnvironment) {
		let settings = environment.settings
		name = SpokenText.name(account.displayName, username: account.username, emoji: settings.emojiInNames)
		if account.acct.contains("@") {
			handle = account.acct
		} else if let server {
			handle = "\(account.acct)@\(server)"
		} else {
			handle = account.acct
		}

		notes = []
		if let moved = account.moved?.value {
			notes.append("Moved to \(moved.acct).")
		}
		if account.bot {
			notes.append("Bot.")
		}
		if account.group == true {
			notes.append("Group.")
		}
		if account.locked {
			notes.append("Approves followers by hand.")
		}

		let note = PostText(html: account.note)
		bio = note.text
			.components(separatedBy: "\n\n")
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
		var links = note.links.filter { $0.url != nil }

		fields = account.fields.map { field in
			let value = PostText(html: field.value)
			links += value.links.filter { $0.url != nil }
			let verified = field.verifiedAt == nil ? "" : ", verified"
			return SpokenText.sentence("\(field.name): \(value.text)\(verified)")
		}
		self.links = links

		counts = [
			SpokenText.count(account.statusesCount, "post"),
			SpokenText.count(account.followingCount, "following", "following"),
			SpokenText.count(account.followersCount, "follower"),
		].joined(separator: ", ") + "."

		var dates = "Joined \(SpokenText.day(account.createdAt, in: environment))."
		if let last = account.lastStatusAt {
			dates += " Last posted \(SpokenText.day(last, in: environment))."
		}
		self.dates = dates
		url = account.url
	}
}

/// A profile: the account, fetched fresh, and its posts.
@MainActor
@Observable
public final class ProfileModel {
	public enum Phase: Equatable, Sendable {
		case loading
		case loaded
		/// The message is a sentence.
		case failed(String)
	}

	public let accountID: String
	/// What's known so far: passed in when opened from a post, then replaced
	/// by the server's current copy.
	public private(set) var account: Account?
	public private(set) var phase: Phase
	/// Their posts and boosts, without replies.
	public let posts: TimelineModel

	private let loadAccount: @Sendable (String) async throws -> Account

	public init(accountID: String, account: Account?, posts: TimelineSource, loadAccount: @escaping @Sendable (String) async throws -> Account) {
		self.accountID = accountID
		self.account = account
		self.loadAccount = loadAccount
		self.posts = TimelineModel(source: posts)
		phase = account == nil ? .loading : .loaded
	}

	public convenience init(accountID: String, account: Account?, client: MastodonClient) {
		self.init(accountID: accountID, account: account, posts: .account(client, id: accountID), loadAccount: { try await client.account(id: $0) })
	}

	/// Fetches the account and the first page of posts.
	public func load() async {
		async let firstPosts: Void = self.posts.loadIfNeeded()
		do {
			account = try await loadAccount(accountID)
			phase = .loaded
		} catch {
			// With a copy from the post, the profile still shows; only a
			// profile with nothing to show fails.
			if account == nil {
				phase = .failed(TimelineModel.message(for: error, loading: "the profile"))
			}
		}
		await firstPosts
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
	private let first: @Sendable () async throws -> Page<Account>
	private let page: @Sendable (PageCursor<Account>) async throws -> Page<Account>

	public init(first: @escaping @Sendable () async throws -> Page<Account>, page: @escaping @Sendable (PageCursor<Account>) async throws -> Page<Account>) {
		self.first = first
		self.page = page
	}

	public static func boosted(statusID: String, client: MastodonClient) -> AccountListModel {
		AccountListModel(first: { try await client.rebloggedBy(statusID: statusID, limit: 80) }, page: { try await client.page($0) })
	}

	public static func favourited(statusID: String, client: MastodonClient) -> AccountListModel {
		AccountListModel(first: { try await client.favouritedBy(statusID: statusID, limit: 80) }, page: { try await client.page($0) })
	}

	public func loadIfNeeded() async {
		switch phase {
		case .initial, .failed: break
		default: return
		}
		phase = .loading
		do {
			let result = try await first()
			accounts = result.items
			next = result.next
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
	public static func label(for account: Account, settings: TextSettings) -> String {
		let name = SpokenText.name(account.displayName, username: account.username, emoji: settings.emojiInNames)
		return name == account.acct ? name : "\(name), \(account.acct)"
	}
}
