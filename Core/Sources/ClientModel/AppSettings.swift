import Foundation
import Observation

/// What activating a post in a timeline or on a profile opens. Inside a
/// thread it's always the details: you're in its thread already.
public enum PostActivation: String, CaseIterable, Sendable {
	case thread
	case details

	/// For the settings: "Its thread".
	public var name: String {
		switch self {
		case .thread: "Its thread"
		case .details: "Its details"
		}
	}
}

/// The app's settings, kept in `UserDefaults`: loaded in `init`, saved as
/// they change.
@MainActor
@Observable
public final class AppSettings {
	public var postActivation: PostActivation {
		didSet { defaults.set(postActivation.rawValue, forKey: Keys.postActivation) }
	}

	/// The tabs, in order. Always holds the Timelines tab, never a repeat.
	public var tabs: [AppTab] {
		get { tabsStorage }
		set {
			tabsStorage = AppTab.cleaned(newValue)
			if let data = try? JSONEncoder().encode(tabsStorage) {
				defaults.set(data, forKey: Keys.tabs)
			}
		}
	}
	private var tabsStorage: [AppTab]

	@ObservationIgnored private let defaults: UserDefaults

	enum Keys {
		static let postActivation = "postActivation"
		static let tabs = "tabs"
	}

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		postActivation = PostActivation(rawValue: defaults.string(forKey: Keys.postActivation) ?? "") ?? .thread
		let stored = defaults.data(forKey: Keys.tabs).flatMap { try? JSONDecoder().decode([AppTab].self, from: $0) }
		tabsStorage = AppTab.cleaned(stored ?? AppTab.defaults)
	}

	// MARK: Tabs

	public func hasTab(_ tab: AppTab) -> Bool {
		tabs.contains { $0.id == tab.id }
	}

	/// Adds a tab at the end, or removes it (unless it's Timelines).
	public func toggleTab(_ tab: AppTab) {
		if hasTab(tab) {
			guard tab.isRemovable else { return }
			tabs.removeAll { $0.id == tab.id }
		} else {
			tabs.append(tab)
		}
	}

	/// Moves a tab one place towards the start (`by: -1`) or the end
	/// (`by: 1`). Returns its new position, counted from 1, or nil when it
	/// can't move that way.
	@discardableResult
	public func moveTab(_ tab: AppTab, by offset: Int) -> Int? {
		guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return nil }
		let target = index + offset
		guard tabs.indices.contains(target) else { return nil }
		var moved = tabs
		moved.swapAt(index, target)
		tabs = moved
		return target + 1
	}
}
