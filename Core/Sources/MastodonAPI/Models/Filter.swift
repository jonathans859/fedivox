import Foundation

/// Where a filter applies. Unknown values from newer servers are kept.
public struct FilterContext: RawRepresentable, Codable, Hashable, Sendable {
	public var rawValue: String
	public init(rawValue: String) { self.rawValue = rawValue }

	/// The home timeline and lists.
	public static let home = FilterContext(rawValue: "home")
	public static let notifications = FilterContext(rawValue: "notifications")
	/// Public timelines: local, federated, hashtags.
	public static let `public` = FilterContext(rawValue: "public")
	/// Threads and conversations.
	public static let thread = FilterContext(rawValue: "thread")
	/// Profiles.
	public static let account = FilterContext(rawValue: "account")

	public static let all: [FilterContext] = [.home, .notifications, .public, .thread, .account]
}

/// What a filter does with a matching post.
public struct FilterAction: RawRepresentable, Codable, Hashable, Sendable {
	public var rawValue: String
	public init(rawValue: String) { self.rawValue = rawValue }

	/// Shown behind a warning naming the filter.
	public static let warn = FilterAction(rawValue: "warn")
	/// Not shown at all.
	public static let hide = FilterAction(rawValue: "hide")
	/// Shown, with its media hidden (Mastodon 4.4 and later).
	public static let blur = FilterAction(rawValue: "blur")
}

/// A filter, as `filtered` on a post carries it: without its keywords.
public struct FilterSummary: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var title: String
	public var context: [FilterContext]
	public var expiresAt: Date?
	public var filterAction: FilterAction

	public init(id: String, title: String, context: [FilterContext], expiresAt: Date? = nil, filterAction: FilterAction) {
		self.id = id
		self.title = title
		self.context = context
		self.expiresAt = expiresAt
		self.filterAction = filterAction
	}
}

/// A filter that matched a post.
public struct FilterResult: Codable, Hashable, Sendable {
	public var filter: FilterSummary
	public var keywordMatches: [String]?
	public var statusMatches: [String]?

	public init(filter: FilterSummary, keywordMatches: [String]? = nil, statusMatches: [String]? = nil) {
		self.filter = filter
		self.keywordMatches = keywordMatches
		self.statusMatches = statusMatches
	}
}

/// A filter with its keywords, for managing filters.
public struct Filter: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var title: String
	public var context: [FilterContext]
	public var expiresAt: Date?
	public var filterAction: FilterAction
	public var keywords: [FilterKeyword]
	/// Posts added to the filter one by one.
	public var statuses: [FilterStatus]?

	public init(id: String, title: String, context: [FilterContext], expiresAt: Date? = nil, filterAction: FilterAction, keywords: [FilterKeyword] = [], statuses: [FilterStatus]? = nil) {
		self.id = id
		self.title = title
		self.context = context
		self.expiresAt = expiresAt
		self.filterAction = filterAction
		self.keywords = keywords
		self.statuses = statuses
	}
}

public struct FilterKeyword: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var keyword: String
	/// Only whole words match: "cat" doesn't match "category".
	public var wholeWord: Bool

	public init(id: String, keyword: String, wholeWord: Bool) {
		self.id = id
		self.keyword = keyword
		self.wholeWord = wholeWord
	}
}

public struct FilterStatus: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var statusID: String

	enum CodingKeys: String, CodingKey {
		case id
		case statusID = "statusId"
	}
}

/// A filter to create or change. Keywords without an id are added;
/// `removedKeywordIDs` are deleted.
public struct FilterDraft: Sendable, Hashable {
	public var title: String
	public var context: [FilterContext]
	public var action: FilterAction
	/// Seconds from now; nil for never. Only sent when `changesExpiry`.
	public var expiresIn: Int?
	public var changesExpiry: Bool
	public var keywords: [Keyword]
	public var removedKeywordIDs: [String]

	public struct Keyword: Sendable, Hashable {
		public var id: String?
		public var keyword: String
		public var wholeWord: Bool

		public init(id: String? = nil, keyword: String, wholeWord: Bool) {
			self.id = id
			self.keyword = keyword
			self.wholeWord = wholeWord
		}
	}

	public init(title: String, context: [FilterContext], action: FilterAction, expiresIn: Int? = nil, changesExpiry: Bool = true, keywords: [Keyword], removedKeywordIDs: [String] = []) {
		self.title = title
		self.context = context
		self.action = action
		self.expiresIn = expiresIn
		self.changesExpiry = changesExpiry
		self.keywords = keywords
		self.removedKeywordIDs = removedKeywordIDs
	}

	/// Form fields for POST or PUT /api/v2/filters. An empty `expires_in`
	/// clears the expiry.
	var fields: [(String, String)] {
		var fields: [(String, String)] = [("title", title), ("filter_action", action.rawValue)]
		fields += context.map { ("context[]", $0.rawValue) }
		if changesExpiry {
			fields.append(("expires_in", expiresIn.map(String.init) ?? ""))
		}
		for (index, keyword) in keywords.enumerated() {
			let prefix = "keywords_attributes[\(index)]"
			if let id = keyword.id {
				fields.append(("\(prefix)[id]", id))
			}
			fields.append(("\(prefix)[keyword]", keyword.keyword))
			fields.append(("\(prefix)[whole_word]", keyword.wholeWord ? "true" : "false"))
		}
		for (offset, id) in removedKeywordIDs.enumerated() {
			let prefix = "keywords_attributes[\(keywords.count + offset)]"
			fields.append(("\(prefix)[id]", id))
			fields.append(("\(prefix)[_destroy]", "true"))
		}
		return fields
	}
}

extension MastodonClient {
	/// Your filters (Mastodon 4.0 and later).
	public func filters() async throws -> [Filter] {
		try await get("/api/v2/filters")
	}

	public func createFilter(_ draft: FilterDraft) async throws -> Filter {
		try await postForm("/api/v2/filters", fields: draft.fields)
	}

	public func updateFilter(id: String, _ draft: FilterDraft) async throws -> Filter {
		try await postForm("/api/v2/filters/\(Self.pathComponent(id))", fields: draft.fields, method: .put)
	}

	public func deleteFilter(id: String) async throws {
		let _: EmptyResponse = try await postForm("/api/v2/filters/\(Self.pathComponent(id))", fields: [], method: .delete)
	}
}
