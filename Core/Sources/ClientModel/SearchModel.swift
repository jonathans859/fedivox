import Foundation
import MastodonAPI
import Observation

/// What a search looks for.
public enum SearchScope: String, CaseIterable, Sendable, Hashable {
	case all
	case people
	case hashtags
	case posts

	public var name: String {
		switch self {
		case .all: "All"
		case .people: "People"
		case .hashtags: "Hashtags"
		case .posts: "Posts"
		}
	}

	var kind: SearchKind? {
		switch self {
		case .all: nil
		case .people: .accounts
		case .hashtags: .hashtags
		case .posts: .statuses
		}
	}
}

/// Searching people, hashtags and posts. A search runs when it's asked
/// for, not on every letter typed.
@MainActor
@Observable
public final class SearchModel {
	public enum Phase: Equatable, Sendable {
		case idle
		case loading
		case loaded
		/// The message is a sentence.
		case failed(String)
	}

	public var query = ""
	public var scope: SearchScope = .all
	public private(set) var phase: Phase = .idle
	public private(set) var accounts: [Account] = []
	public private(set) var hashtags: [Tag] = []
	public private(set) var statuses: [Status] = []
	public private(set) var isLoadingMore = false
	/// Why more results couldn't be loaded, as a sentence.
	public private(set) var moreProblem: String?
	/// More of one kind may be there (not for All, which shows the first few
	/// of each).
	public private(set) var hasMore = false
	/// What the results are for, once searched.
	public private(set) var searched: String?

	private var searchedScope: SearchScope = .all
	private var generation = 0
	private var now = Date()
	private let pageSize: Int
	private let clock: @Sendable () -> Date
	/// The texts rendered for the posts found, kept between redraws.
	private let labels = RenderMemo<Status, String>()
	private let summaries = RenderMemo<Status, PostSummary>()
	private let find: @Sendable (_ query: String, _ kind: SearchKind?, _ offset: Int, _ limit: Int) async throws -> SearchResults

	public init(
		pageSize: Int = 20,
		clock: @escaping @Sendable () -> Date = { Date() },
		find: @escaping @Sendable (_ query: String, _ kind: SearchKind?, _ offset: Int, _ limit: Int) async throws -> SearchResults
	) {
		self.pageSize = pageSize
		self.clock = clock
		self.find = find
	}

	public convenience init(client: MastodonClient) {
		self.init { query, kind, offset, limit in
			try await client.search(query, kind: kind, limit: limit, offset: offset)
		}
	}

	public var isEmpty: Bool {
		accounts.isEmpty && hashtags.isEmpty && statuses.isEmpty
	}

	/// Searches for `query` in `scope`. A newer search wins over one still
	/// running. An empty query clears the results.
	public func search() async {
		let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
		generation += 1
		let mine = generation
		moreProblem = nil
		guard !text.isEmpty else {
			clear()
			return
		}
		let scope = scope
		phase = .loading
		do {
			let results = try await find(text, scope.kind, 0, pageSize)
			guard mine == generation else { return }
			accounts = results.accounts
			hashtags = results.hashtags
			statuses = results.statuses
			searched = text
			searchedScope = scope
			hasMore = scope != .all && count(of: scope, in: results) >= pageSize
			now = clock()
			phase = .loaded
		} catch is CancellationError {
		} catch {
			guard mine == generation else { return }
			phase = .failed(TimelineModel.message(for: error, loading: "the results"))
		}
	}

	/// The next results of the one kind searched.
	public func loadMore() async {
		guard hasMore, !isLoadingMore, phase == .loaded, let text = searched, let kind = searchedScope.kind else { return }
		let mine = generation
		isLoadingMore = true
		moreProblem = nil
		defer { isLoadingMore = false }
		do {
			let results = try await find(text, kind, count(of: searchedScope), pageSize)
			guard mine == generation else { return }
			let knownAccounts = Set(accounts.map(\.id))
			accounts += results.accounts.filter { !knownAccounts.contains($0.id) }
			let knownTags = Set(hashtags.map { $0.name.lowercased() })
			hashtags += results.hashtags.filter { !knownTags.contains($0.name.lowercased()) }
			let knownPosts = Set(statuses.map(\.id))
			statuses += results.statuses.filter { !knownPosts.contains($0.id) }
			hasMore = count(of: searchedScope, in: results) >= pageSize
		} catch is CancellationError {
		} catch {
			moreProblem = TimelineModel.message(for: error, loading: "more results")
		}
	}

	private func clear() {
		accounts = []
		hashtags = []
		statuses = []
		searched = nil
		hasMore = false
		phase = .idle
	}

	private func count(of scope: SearchScope, in results: SearchResults? = nil) -> Int {
		switch scope {
		case .people: results?.accounts.count ?? accounts.count
		case .hashtags: results?.hashtags.count ?? hashtags.count
		case .posts: results?.statuses.count ?? statuses.count
		case .all: 0
		}
	}

	/// "2 people, 1 hashtag and 12 posts.", or "No results."
	public var summary: String {
		var parts: [String] = []
		if !accounts.isEmpty { parts.append(Self.count(accounts.count, "person", "people")) }
		if !hashtags.isEmpty { parts.append(Self.count(hashtags.count, "hashtag", "hashtags")) }
		if !statuses.isEmpty { parts.append(Self.count(statuses.count, "post", "posts")) }
		guard let last = parts.popLast() else { return "No results." }
		if parts.isEmpty { return "\(last)." }
		return "\(parts.joined(separator: ", ")) and \(last)."
	}

	private static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
		"\(value.formatted()) \(value == 1 ? singular : plural)"
	}

	/// What VoiceOver reads for a post in the results.
	public func label(for status: Status, templates: PostTemplates, settings: TextSettings) -> String {
		let context = RenderContext(settings: settings, now: now, templates: templates)
		return labels.value(for: status, id: status.id, in: context) {
			templates.label(for: status, in: context.environment)
		}
	}

	/// What a post's row shows on screen.
	public func summary(for status: Status, settings: TextSettings) -> PostSummary {
		let context = RenderContext(settings: settings, now: now)
		return summaries.value(for: status, id: status.id, in: context) {
			PostSummary(status: status, in: context.environment)
		}
	}

	/// "Alice, alice@example.social".
	public func label(for account: Account, settings: TextSettings) -> String {
		let name = SpokenText.name(of: account, settings: settings)
		return name == account.acct ? name : "\(name), \(account.acct)"
	}
}
