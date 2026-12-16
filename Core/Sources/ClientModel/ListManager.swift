import Foundation
import MastodonAPI
import Observation

/// Your lists: adding, changing and deleting them.
@MainActor
@Observable
public final class ListManager {
	public private(set) var lists: [MastodonList] = []
	public private(set) var phase: FilterManager.Phase = .loading
	private let client: MastodonClient

	public init(client: MastodonClient) {
		self.client = client
	}

	public func load() async {
		do {
			lists = try await client.lists().sorted(by: Self.byTitle)
			phase = .loaded
		} catch is CancellationError {
		} catch {
			phase = .failed(FilterManager.message(error))
		}
	}

	/// Saves a new list, or changes one; answers why it failed, or nil.
	public func save(_ draft: ListDraft) async -> String? {
		let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !title.isEmpty else { return "Give the list a name." }
		do {
			if let id = draft.listID {
				let saved = try await client.updateList(id: id, title: title, repliesPolicy: draft.repliesPolicy, exclusive: draft.exclusive)
				lists = lists.map { $0.id == id ? saved : $0 }.sorted(by: Self.byTitle)
			} else {
				let created = try await client.createList(title: title, repliesPolicy: draft.repliesPolicy, exclusive: draft.exclusive)
				lists = (lists + [created]).sorted(by: Self.byTitle)
			}
			return nil
		} catch {
			return "Couldn't save the list. \(FilterManager.message(error))"
		}
	}

	public func delete(_ list: MastodonList) async -> String? {
		do {
			try await client.deleteList(id: list.id)
			lists.removeAll { $0.id == list.id }
			return nil
		} catch {
			return "Couldn't delete \(list.title). \(FilterManager.message(error))"
		}
	}

	static func byTitle(_ a: MastodonList, _ b: MastodonList) -> Bool {
		a.title.localizedStandardCompare(b.title) == .orderedAscending
	}
}

/// A list's name and settings, as edited.
public struct ListDraft: Sendable, Hashable {
	public let listID: String?
	public var title: String
	public var repliesPolicy: MastodonList.RepliesPolicy
	public var exclusive: Bool

	public init() {
		listID = nil
		title = ""
		repliesPolicy = .list
		exclusive = false
	}

	public init(editing list: MastodonList) {
		listID = list.id
		title = list.title
		repliesPolicy = list.repliesPolicy ?? .list
		exclusive = list.exclusive ?? false
	}

	public static let policies: [MastodonList.RepliesPolicy] = [.list, .followed, .none]

	public static func name(_ policy: MastodonList.RepliesPolicy) -> String {
		switch policy {
		case .followed: "To anyone you follow"
		case .list: "To members of the list"
		case .none: "None"
		default: policy.rawValue.capitalized
		}
	}
}

/// The people on one list: removing them, and finding people you follow
/// to add.
@MainActor
@Observable
public final class ListMembers {
	public let list: MastodonList
	public private(set) var members: [Account] = []
	public private(set) var phase: FilterManager.Phase = .loading
	/// People you follow matching `query`, not on the list yet.
	public private(set) var candidates: [Account] = []
	private let client: MastodonClient

	public init(list: MastodonList, client: MastodonClient) {
		self.list = list
		self.client = client
	}

	public func load() async {
		do {
			members = try await client.listMembers(id: list.id)
			phase = .loaded
		} catch is CancellationError {
		} catch {
			phase = .failed(FilterManager.message(error))
		}
	}

	/// Looks for people you follow; an empty query clears the results.
	public func search(_ query: String) async {
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmed.isEmpty else {
			candidates = []
			return
		}
		guard let found = try? await client.searchFollowing(trimmed) else { return }
		let onList = Set(members.map(\.id))
		candidates = found.filter { !onList.contains($0.id) }
	}

	/// Answers what to say: what happened, or why it didn't.
	public func add(_ account: Account) async -> String {
		do {
			try await client.addToList(id: list.id, accountIDs: [account.id])
			members.append(account)
			candidates.removeAll { $0.id == account.id }
			return "Added to \(list.title)."
		} catch {
			return "Couldn't add them. \(FilterManager.message(error))"
		}
	}

	public func remove(_ account: Account) async -> String {
		do {
			try await client.removeFromList(id: list.id, accountIDs: [account.id])
			members.removeAll { $0.id == account.id }
			return "Removed from \(list.title)."
		} catch {
			return "Couldn't remove them. \(FilterManager.message(error))"
		}
	}
}

/// Which of your lists one person is on, from their profile.
@MainActor
@Observable
public final class ListMembership {
	public private(set) var lists: [MastodonList] = []
	public private(set) var memberOf: Set<String> = []
	public private(set) var phase: FilterManager.Phase = .loading
	private let accountID: String
	private let client: MastodonClient

	public init(accountID: String, client: MastodonClient) {
		self.accountID = accountID
		self.client = client
	}

	public func load() async {
		do {
			async let all = client.lists()
			async let containing = client.lists(containing: accountID)
			lists = try await all.sorted(by: ListManager.byTitle)
			memberOf = Set(try await containing.map(\.id))
			phase = .loaded
		} catch is CancellationError {
		} catch {
			phase = .failed(FilterManager.message(error))
		}
	}

	/// Adds them to the list or takes them off; answers what to say.
	public func toggle(_ list: MastodonList) async -> String {
		let isMember = memberOf.contains(list.id)
		do {
			if isMember {
				try await client.removeFromList(id: list.id, accountIDs: [accountID])
				memberOf.remove(list.id)
				return "Removed from \(list.title)."
			} else {
				try await client.addToList(id: list.id, accountIDs: [accountID])
				memberOf.insert(list.id)
				return "Added to \(list.title)."
			}
		} catch {
			return "Couldn't change \(list.title). \(FilterManager.message(error))"
		}
	}
}
