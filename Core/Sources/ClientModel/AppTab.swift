import Foundation
import MastodonAPI

/// A timeline on the Timelines tab, which can also have a tab of its own:
/// Home, Notifications, Mentions, a list, a hashtag. `timelines` is the
/// Timelines tab itself; My profile and Settings always follow it at the
/// end of the tab bar.
public struct AppTab: Codable, Hashable, Sendable, Identifiable {
	public enum Kind: Codable, Hashable, Sendable {
		case home
		case notifications
		case search
		/// The list of every other timeline, where tabs are added.
		case timelines
		case mentions
		/// Private conversations.
		case directMessages
		case bookmarks
		case favourites
		case local
		case federated
		case list(id: String)
		/// Without the `#`.
		case hashtag(String)
		/// Your own profile.
		case profile
		case settings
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
		case .search: "search"
		case .timelines: "timelines"
		case .mentions: "mentions"
		case .directMessages: "directMessages"
		case .bookmarks: "bookmarks"
		case .favourites: "favourites"
		case .local: "local"
		case .federated: "federated"
		case .list(let id): "list:\(id)"
		case .hashtag(let name): "hashtag:\(name.lowercased())"
		case .profile: "profile"
		case .settings: "settings"
		}
	}

	/// The posts it shows, for the timelines that are plain lists of posts.
	public var statusTimeline: StatusTimeline? {
		switch kind {
		case .bookmarks: .bookmarks
		case .favourites: .favourites
		case .local: .local
		case .federated: .federated
		case .list(let id): .list(id)
		case .hashtag(let name): .hashtag(name)
		case .home, .notifications, .search, .timelines, .mentions, .directMessages, .profile, .settings: nil
		}
	}

	public static let home = AppTab(.home, title: "Home")
	public static let notifications = AppTab(.notifications, title: "Notifications")
	public static let search = AppTab(.search, title: "Search")
	public static let timelines = AppTab(.timelines, title: "Timelines")
	public static let mentions = AppTab(.mentions, title: "Mentions")
	public static let directMessages = AppTab(.directMessages, title: "Direct messages")
	public static let bookmarks = AppTab(.bookmarks, title: "Bookmarks")
	public static let favourites = AppTab(.favourites, title: "Favourites")
	public static let local = AppTab(.local, title: "Local")
	public static let federated = AppTab(.federated, title: "Federated")
	public static let profile = AppTab(.profile, title: "My profile")
	public static let settings = AppTab(.settings, title: "Settings")

	/// The tabs at the end of every tab bar, after the timelines.
	public static let trailing: [AppTab] = [.timelines, .profile, .settings]

	public static func list(_ list: MastodonList) -> AppTab {
		AppTab(.list(id: list.id), title: list.title)
	}

	public static func hashtag(_ name: String) -> AppTab {
		AppTab(.hashtag(name), title: "#\(name)")
	}
}
