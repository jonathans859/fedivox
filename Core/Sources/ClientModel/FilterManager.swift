import Foundation
import MastodonAPI
import Observation

/// Your server's filters: listing, adding, changing and deleting them.
@MainActor
@Observable
public final class FilterManager {
	public enum Phase: Equatable, Sendable {
		case loading
		case loaded
		case failed(String)
	}

	public struct Services: Sendable {
		public var load: @Sendable () async throws -> [Filter]
		public var create: @Sendable (FilterDraft) async throws -> Filter
		public var update: @Sendable (String, FilterDraft) async throws -> Filter
		public var delete: @Sendable (String) async throws -> Void

		public init(
			load: @escaping @Sendable () async throws -> [Filter],
			create: @escaping @Sendable (FilterDraft) async throws -> Filter,
			update: @escaping @Sendable (String, FilterDraft) async throws -> Filter,
			delete: @escaping @Sendable (String) async throws -> Void
		) {
			self.load = load
			self.create = create
			self.update = update
			self.delete = delete
		}
	}

	public private(set) var filters: [Filter] = []
	public private(set) var phase: Phase = .loading
	private let services: Services
	private let now: @Sendable () -> Date

	public init(services: Services, now: @escaping @Sendable () -> Date = { Date() }) {
		self.services = services
		self.now = now
	}

	public convenience init(client: MastodonClient) {
		self.init(services: Services(
			load: { try await client.filters() },
			create: { try await client.createFilter($0) },
			update: { try await client.updateFilter(id: $0, $1) },
			delete: { try await client.deleteFilter(id: $0) }
		))
	}

	public func load() async {
		do {
			filters = try await services.load()
			phase = .loaded
		} catch is CancellationError {
		} catch {
			phase = .failed(Self.message(error))
		}
	}

	/// Saves a new or changed filter; answers why it failed, or nil.
	public func save(_ editor: FilterEditor) async -> String? {
		if let reason = editor.invalidReason {
			return reason
		}
		do {
			let draft = editor.draft
			if let id = editor.filterID {
				let saved = try await services.update(id, draft)
				if let index = filters.firstIndex(where: { $0.id == id }) {
					filters[index] = saved
				}
			} else {
				filters.append(try await services.create(draft))
			}
			return nil
		} catch {
			return "Couldn't save the filter. \(Self.message(error))"
		}
	}

	/// Deletes a filter; answers why it failed, or nil.
	public func delete(_ filter: Filter) async -> String? {
		do {
			try await services.delete(filter.id)
			filters.removeAll { $0.id == filter.id }
			return nil
		} catch {
			return "Couldn't delete \(filter.title). \(Self.message(error))"
		}
	}

	/// "Hidden in home and notifications, 3 keywords, until 4 p.m."
	public func summary(of filter: Filter) -> String {
		let action = FilterEditor.actionName(filter.filterAction)
		let places = filter.context.map(FilterEditor.contextName).formatted(.list(type: .and))
		var parts = ["\(action) in \(places.lowercased())"]
		let count = filter.keywords.count
		parts.append(count == 1 ? "1 keyword" : "\(count.formatted()) keywords")
		if let expiry = filter.expiresAt {
			parts.append(expiry > now() ? "until \(expiry.formatted(date: .abbreviated, time: .shortened))" : "expired")
		}
		return parts.joined(separator: ", ")
	}

	static func message(_ error: Error) -> String {
		(error as? MastodonError)?.message ?? "Try again."
	}
}

/// One filter being added or changed.
@MainActor
@Observable
public final class FilterEditor {
	public enum Expiry: Hashable, Sendable, CaseIterable {
		case keep
		case never
		case minutes30, hour1, hours6, hours12, day1, week1

		public var seconds: Int? {
			switch self {
			case .keep, .never: nil
			case .minutes30: 1800
			case .hour1: 3600
			case .hours6: 6 * 3600
			case .hours12: 12 * 3600
			case .day1: 86400
			case .week1: 7 * 86400
			}
		}

		public var name: String {
			switch self {
			case .keep: "Keep as it is"
			case .never: "Never"
			case .minutes30: "In 30 minutes"
			case .hour1: "In 1 hour"
			case .hours6: "In 6 hours"
			case .hours12: "In 12 hours"
			case .day1: "In 1 day"
			case .week1: "In 1 week"
			}
		}
	}

	public struct Keyword: Identifiable, Hashable, Sendable {
		public let id: UUID
		/// The server's id, for one that exists.
		public let serverID: String?
		public var text: String
		public var wholeWord: Bool

		public init(serverID: String? = nil, text: String, wholeWord: Bool = true) {
			id = UUID()
			self.serverID = serverID
			self.text = text
			self.wholeWord = wholeWord
		}
	}

	public let filterID: String?
	public var title: String
	public var contexts: Set<FilterContext>
	public var action: FilterAction
	public var expiry: Expiry
	public private(set) var keywords: [Keyword]
	private var removedIDs: [String] = []

	/// A new filter: hidden behind a warning, everywhere but profiles.
	public init() {
		filterID = nil
		title = ""
		contexts = [.home, .notifications, .public, .thread]
		action = .warn
		expiry = .never
		keywords = []
	}

	public init(editing filter: Filter) {
		filterID = filter.id
		title = filter.title
		contexts = Set(filter.context)
		action = filter.filterAction
		expiry = .keep
		keywords = filter.keywords.map { Keyword(serverID: $0.id, text: $0.keyword, wholeWord: $0.wholeWord) }
	}

	public var isNew: Bool { filterID == nil }

	/// The expiry choices: keeping the current one only applies to a
	/// filter that exists.
	public var expiryChoices: [Expiry] {
		Expiry.allCases.filter { $0 != .keep || !isNew }
	}

	public func addKeyword(_ text: String, wholeWord: Bool = true) {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty,
			!keywords.contains(where: { $0.text.caseInsensitiveCompare(trimmed) == .orderedSame })
		else { return }
		keywords.append(Keyword(text: trimmed, wholeWord: wholeWord))
	}

	public func removeKeyword(_ id: UUID) {
		guard let index = keywords.firstIndex(where: { $0.id == id }) else { return }
		if let serverID = keywords[index].serverID {
			removedIDs.append(serverID)
		}
		keywords.remove(at: index)
	}

	public func setWholeWord(_ wholeWord: Bool, for id: UUID) {
		guard let index = keywords.firstIndex(where: { $0.id == id }) else { return }
		keywords[index].wholeWord = wholeWord
	}

	/// Why it can't be saved yet, as a sentence; nil when it can.
	public var invalidReason: String? {
		if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			return "Give the filter a name."
		}
		if contexts.isEmpty {
			return "Choose at least one place to filter."
		}
		if keywords.isEmpty {
			return "Add at least one word or phrase."
		}
		return nil
	}

	var draft: FilterDraft {
		FilterDraft(
			title: title.trimmingCharacters(in: .whitespacesAndNewlines),
			context: FilterContext.all.filter(contexts.contains),
			action: action,
			expiresIn: expiry.seconds,
			changesExpiry: expiry != .keep,
			keywords: keywords.map { FilterDraft.Keyword(id: $0.serverID, keyword: $0.text, wholeWord: $0.wholeWord) },
			removedKeywordIDs: removedIDs
		)
	}

	public static let actions: [FilterAction] = [.warn, .hide, .blur]

	public static func actionName(_ action: FilterAction) -> String {
		switch action {
		case .warn: "Hidden behind a warning"
		case .hide: "Hidden completely"
		case .blur: "Media hidden"
		default: action.rawValue.capitalized
		}
	}

	public static func contextName(_ context: FilterContext) -> String {
		switch context {
		case .home: "Home and lists"
		case .notifications: "Notifications"
		case .public: "Public timelines"
		case .thread: "Conversations"
		case .account: "Profiles"
		default: context.rawValue.capitalized
		}
	}
}
