import Foundation
import MastodonAPI
import Observation

/// Filters kept on this device only, applied like the server's: same
/// words, places, actions and endings. Saved as JSON in UserDefaults.
@MainActor
@Observable
public final class LocalFilters {
	public private(set) var filters: [Filter]
	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored private let now: @Sendable () -> Date
	/// What matched each post, so a timeline isn't searched on every redraw.
	@ObservationIgnored private var matches: [String: [FilterResult]] = [:]

	static let key = "localFilters"

	public init(defaults: UserDefaults = .standard, now: @escaping @Sendable () -> Date = { Date() }) {
		self.defaults = defaults
		self.now = now
		let stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Filter].self, from: $0) }
		filters = stored ?? []
	}

	/// For a `FilterManager`, so the same screens manage these.
	public var services: FilterManager.Services {
		FilterManager.Services(
			load: { [weak self] in await self?.filters ?? [] },
			create: { [weak self] draft in
				guard let self else { throw CancellationError() }
				return await self.save(draft, id: nil)
			},
			update: { [weak self] id, draft in
				guard let self else { throw CancellationError() }
				return await self.save(draft, id: id)
			},
			delete: { [weak self] id in await self?.remove(id) }
		)
	}

	func save(_ draft: FilterDraft, id: String?) -> Filter {
		let existing = id.flatMap { id in filters.first { $0.id == id } }
		var keywords = (existing?.keywords ?? []).filter { !draft.removedKeywordIDs.contains($0.id) }
		for keyword in draft.keywords {
			if let id = keyword.id, let index = keywords.firstIndex(where: { $0.id == id }) {
				keywords[index].keyword = keyword.keyword
				keywords[index].wholeWord = keyword.wholeWord
			} else {
				keywords.append(FilterKeyword(id: UUID().uuidString, keyword: keyword.keyword, wholeWord: keyword.wholeWord))
			}
		}
		let expiresAt = draft.changesExpiry ? draft.expiresIn.map { now().addingTimeInterval(TimeInterval($0)) } : existing?.expiresAt
		let filter = Filter(
			id: existing?.id ?? "local-\(UUID().uuidString)",
			title: draft.title,
			context: draft.context,
			expiresAt: expiresAt,
			filterAction: draft.action,
			keywords: keywords
		)
		if let index = filters.firstIndex(where: { $0.id == filter.id }) {
			filters[index] = filter
		} else {
			filters.append(filter)
		}
		store()
		return filter
	}

	func remove(_ id: String) {
		filters.removeAll { $0.id == id }
		store()
	}

	private func store() {
		matches = [:]
		if let data = try? JSONEncoder().encode(filters) {
			defaults.set(data, forKey: Self.key)
		}
	}

	/// The filters whose words appear in the post (for a boost, the boosted
	/// post): its text, content warning, picture descriptions and poll.
	public func results(for status: Status) -> [FilterResult] {
		guard !filters.isEmpty else { return [] }
		let post = status.displayed
		if let known = matches[post.id] {
			return known
		}
		var parts = [post.spoilerText, PostText(html: post.content, mentions: post.mentions).text]
		parts += post.mediaAttachments.compactMap(\.description)
		parts += post.poll?.options.map(\.title) ?? []
		let text = parts.joined(separator: "\n")
		let found = filters.compactMap { filter -> FilterResult? in
			let words = filter.keywords.filter { Self.text(text, contains: $0) }.map(\.keyword)
			guard !words.isEmpty else { return nil }
			let summary = FilterSummary(id: filter.id, title: filter.title, context: filter.context, expiresAt: filter.expiresAt, filterAction: filter.filterAction)
			return FilterResult(filter: summary, keywordMatches: words)
		}
		matches[post.id] = found
		return found
	}

	/// Ignoring case; a whole word has no letter, digit or underscore
	/// right before or after it, as on Mastodon.
	static func text(_ text: String, contains keyword: FilterKeyword) -> Bool {
		let word = keyword.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !word.isEmpty else { return false }
		guard keyword.wholeWord else {
			return text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
		}
		let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: word) + "(?![\\p{L}\\p{N}_])"
		guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
		return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
	}
}

extension TimelineItem {
	/// The server's matches plus this device's.
	@MainActor
	public func filterResults(with local: LocalFilters?) -> [FilterResult] {
		guard let local, let status = filteredStatus else { return filterResults }
		return filterResults + local.results(for: status)
	}
}
