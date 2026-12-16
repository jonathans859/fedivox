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

	/// Each link, mention and hashtag in a post is its own VoiceOver action
	/// ("Open @alice"). Off, one "Open links" action lists them.
	public var linksAsActions: Bool {
		didSet { defaults.set(linksAsActions, forKey: Keys.linksAsActions) }
	}

	/// New posts and notifications arrive while the app is open, through
	/// the server's streaming connection. Off, they come with a refresh.
	public var liveUpdates: Bool {
		didSet { defaults.set(liveUpdates, forKey: Keys.liveUpdates) }
	}

	@ObservationIgnored private let defaults: UserDefaults

	enum Keys {
		static let postActivation = "postActivation"
		static let linksAsActions = "linksAsActions"
		static let liveUpdates = "liveUpdates"
	}

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		postActivation = PostActivation(rawValue: defaults.string(forKey: Keys.postActivation) ?? "") ?? .thread
		linksAsActions = defaults.object(forKey: Keys.linksAsActions) as? Bool ?? true
		liveUpdates = defaults.object(forKey: Keys.liveUpdates) as? Bool ?? true
	}
}
