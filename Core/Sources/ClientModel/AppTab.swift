import Foundation
import MastodonAPI

/// A tab in the tab bar: Home, Notifications, Timelines, or any timeline the
/// person gave a tab of its own.
public struct AppTab: Codable, Hashable, Sendable, Identifiable {
	public enum Kind: Codable, Hashable, Sendable {
		case home
		case notifications
		/// The list of every other timeline, where tabs are added.
		case timelines
		case mentions
		case bookmarks
		case favourites
		case local
		case federated
		case list(id: String)
		/// Without the `#`.
		case hashtag(String)
	}

	public var kind: Kind
	/// What the tab bar says: "Home", a list's name, "#swift".
	public var title: String

	public init(_ kind: Kind, title: String) {
		self.kind = kind
		self.title = title
	}

	public var id: String {
		switch kind {
		case .home: "home"
		case .notifications: "notifications"
		case .timelines: "timelines"
		case .mentions: "mentions"
		case .bookmarks: "bookmarks"
		case .favourites: "favourites"
		case .local: "local"
		case .federated: "federated"
		case .list(let id): "list:\(id)"
		case .hashtag(let name): "hashtag:\(name.lowercased())"
		}
	}

	/// The Timelines tab can't go: it's where tabs are added back.
	public var isRemovable: Bool { kind != .timelines }

	/// The posts it shows, for the timelines that are plain lists of posts.
	public var statusTimeline: StatusTimeline? {
		switch kind {
		case .bookmarks: .bookmarks
		case .favourites: .favourites
		case .local: .local
		case .federated: .federated
		case .list(let id): .list(id)
		case .hashtag(let name): .hashtag(name)
		case .home, .notifications, .timelines, .mentions: nil
		}
	}

	public static let home = AppTab(.home, title: "Home")
	public static let notifications = AppTab(.notifications, title: "Notifications")
	public static let timelines = AppTab(.timelines, title: "Timelines")
	public static let mentions = AppTab(.mentions, title: "Mentions")
	public static let bookmarks = AppTab(.bookmarks, title: "Bookmarks")
	public static let favourites = AppTab(.favourites, title: "Favourites")
	public static let local = AppTab(.local, title: "Local")
	public static let federated = AppTab(.federated, title: "Federated")

	public static func list(_ list: MastodonList) -> AppTab {
		AppTab(.list(id: list.id), title: list.title)
	}

	public static func hashtag(_ name: String) -> AppTab {
		AppTab(.hashtag(name), title: "#\(name)")
	}

	public static let defaults: [AppTab] = [.home, .notifications, .timelines]

	/// A stored list made usable: no repeats, and the Timelines tab always
	/// there (at the end if it went missing).
	static func cleaned(_ tabs: [AppTab]) -> [AppTab] {
		var seen: Set<String> = []
		var result = tabs.filter { seen.insert($0.id).inserted }
		if !result.contains(.timelines) {
			result.append(.timelines)
		}
		return result
	}
}
