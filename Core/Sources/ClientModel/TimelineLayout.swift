import Foundation
import MastodonAPI
import Observation

/// One account's timelines, in the order the person chose on the Timelines
/// tab, and which of them have a tab. The tab bar shows those in the same
/// order, then the Timelines tab. Kept per account in `UserDefaults`.
@MainActor
@Observable
public final class TimelineLayout {
	/// Every timeline, in order: the fixed ones, then lists and followed
	/// hashtags as the server reports them.
	public private(set) var timelines: [AppTab]
	private var tabIDs: Set<String>

	@ObservationIgnored private let defaults: UserDefaults
	@ObservationIgnored private let key: String

	private struct Stored: Codable {
		var timelines: [AppTab]
		var tabs: [String]
	}

	public static let fixed: [AppTab] = [.home, .notifications, .search, .mentions, .directMessages, .bookmarks, .favourites, .local, .federated]
	static let defaultTabs: Set<String> = [AppTab.home.id, AppTab.notifications.id, AppTab.search.id]

	public init(accountID: String, defaults: UserDefaults = .standard) {
		self.defaults = defaults
		key = "timelineLayout.\(accountID)"
		let stored = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
		var timelines = stored?.timelines ?? Self.fixed
		var tabIDs = stored.map { Set($0.tabs) } ?? Self.defaultTabs
		// Fixed timelines added in a later version go at the end, with a tab
		// if new layouts give them one.
		for tab in Self.fixed where !timelines.contains(where: { $0.id == tab.id }) {
			timelines.append(tab)
			if Self.defaultTabs.contains(tab.id) {
				tabIDs.insert(tab.id)
			}
		}
		var seen: Set<String> = []
		let trailing = Set(AppTab.trailing.map(\.id))
		self.timelines = timelines.filter { !trailing.contains($0.id) && seen.insert($0.id).inserted }
		self.tabIDs = tabIDs
	}

	/// The tab bar: the timelines that have a tab, in order, then Timelines,
	/// My profile and Settings.
	public var tabBar: [AppTab] {
		timelines.filter { tabIDs.contains($0.id) } + AppTab.trailing
	}

	public func hasTab(_ tab: AppTab) -> Bool {
		tabIDs.contains(tab.id)
	}

	/// Gives a timeline a tab, or takes it away.
	public func toggleTab(_ tab: AppTab) {
		if tabIDs.contains(tab.id) {
			tabIDs.remove(tab.id)
		} else if timelines.contains(where: { $0.id == tab.id }) {
			tabIDs.insert(tab.id)
		}
		save()
	}

	/// Moves a timeline one place up (`by: -1`) or down (`by: 1`). Returns
	/// its new position, counted from 1, or nil when it can't move that way.
	@discardableResult
	public func move(_ tab: AppTab, by offset: Int) -> Int? {
		guard let index = timelines.firstIndex(where: { $0.id == tab.id }), timelines.indices.contains(index + offset) else { return nil }
		timelines.swapAt(index, index + offset)
		save()
		return index + offset + 1
	}

	/// Moves timelines by dragging.
	public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
		var moved = timelines
		let items = source.sorted().map { moved[$0] }
		for index in source.sorted(by: >) {
			moved.remove(at: index)
		}
		let before = source.filter { $0 < destination }.count
		moved.insert(contentsOf: items, at: destination - before)
		timelines = moved
		save()
	}

	/// Brings in the account's lists and followed hashtags: new ones at the
	/// end, gone ones (and their tabs) removed, renamed lists renamed.
	public func update(lists: [MastodonList], hashtags: [Tag]) {
		let current = lists.map(AppTab.list) + hashtags.map { AppTab.hashtag($0.name) }
		let byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
		var updated: [AppTab] = timelines.compactMap { tab in
			switch tab.kind {
			case .list, .hashtag: byID[tab.id]
			default: tab
			}
		}
		let known = Set(updated.map(\.id))
		var seen = known
		updated += current.filter { !known.contains($0.id) && seen.insert($0.id).inserted }
		guard updated != timelines else { return }
		timelines = updated
		tabIDs.formIntersection(Set(updated.map(\.id)))
		save()
	}

	private func save() {
		let stored = Stored(timelines: timelines, tabs: timelines.map(\.id).filter(tabIDs.contains))
		if let data = try? JSONEncoder().encode(stored) {
			defaults.set(data, forKey: key)
		}
	}
}
