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

	/// Short sounds for new live posts and for your own actions (sent,
	/// done, failed). Extra to VoiceOver and the vibrations, never instead.
	public var uiSounds: Bool {
		didSet { defaults.set(uiSounds, forKey: Keys.uiSounds) }
	}

	/// Keyboard shortcuts; only changes from the defaults are kept.
	public var shortcuts: ShortcutMap {
		didSet {
			if let data = try? JSONEncoder().encode(shortcuts) {
				defaults.set(data, forKey: Keys.shortcuts)
			}
		}
	}

	@ObservationIgnored private let defaults: UserDefaults

	enum Keys {
		static let postActivation = "postActivation"
		static let linksAsActions = "linksAsActions"
		static let liveUpdates = "liveUpdates"
		static let uiSounds = "uiSounds"
		static let shortcuts = "shortcuts"
	}

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		postActivation = PostActivation(rawValue: defaults.string(forKey: Keys.postActivation) ?? "") ?? .thread
		linksAsActions = defaults.object(forKey: Keys.linksAsActions) as? Bool ?? true
		liveUpdates = defaults.object(forKey: Keys.liveUpdates) as? Bool ?? true
		uiSounds = defaults.object(forKey: Keys.uiSounds) as? Bool ?? true
		shortcuts = defaults.data(forKey: Keys.shortcuts).flatMap { try? JSONDecoder().decode(ShortcutMap.self, from: $0) } ?? .default
	}
}
