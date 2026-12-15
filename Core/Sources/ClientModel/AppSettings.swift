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

	@ObservationIgnored private let defaults: UserDefaults

	enum Keys {
		static let postActivation = "postActivation"
	}

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		postActivation = PostActivation(rawValue: defaults.string(forKey: Keys.postActivation) ?? "") ?? .thread
	}
}
