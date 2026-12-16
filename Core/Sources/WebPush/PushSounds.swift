import Foundation

/// A sound a push notification can play: one of the app's own (files in
/// the app and its notification extension), the iPhone's notification
/// sound, or none.
public struct PushSound: Hashable, Sendable, Identifiable {
	public let id: String
	public let name: String

	/// The file in the bundle, for the app's own sounds.
	public var fileName: String? {
		id == Self.system.id || id == Self.silent.id ? nil : "\(id).caf"
	}

	/// The iPhone's own notification sound.
	public static let system = PushSound(id: "default", name: "iPhone notification sound")
	public static let silent = PushSound(id: "none", name: "No sound")

	/// The app's own, picked by ear from notificationsounds.com (CC BY 4.0,
	/// credited in Settings and the README), peaks evened out to -1 dBFS.
	public static let bundled: [PushSound] = [
		PushSound(id: "abduction", name: "Abduction"),
		PushSound(id: "accomplished", name: "Accomplished"),
		PushSound(id: "appointed", name: "Appointed"),
		PushSound(id: "bubbling-up", name: "Bubbling up"),
		PushSound(id: "buzzy", name: "Buzzy"),
		PushSound(id: "checked-off", name: "Checked off"),
		PushSound(id: "cheerful", name: "Cheerful"),
		PushSound(id: "come-here", name: "Come here"),
		PushSound(id: "communication-channel", name: "Communication channel"),
		PushSound(id: "direct", name: "Direct"),
		PushSound(id: "for-sure", name: "For sure"),
		PushSound(id: "jokingly", name: "Jokingly"),
		PushSound(id: "just-maybe", name: "Just maybe"),
		PushSound(id: "microbounce", name: "Microbounce"),
		PushSound(id: "robot", name: "Robot can't believe his eyes"),
		PushSound(id: "salient", name: "Salient"),
		PushSound(id: "wind-up-1", name: "Wind up 1"),
		PushSound(id: "wind-up-4", name: "Wind up 4"),
	]

	/// Everything a kind of notification can be set to, in the order offered.
	public static let all: [PushSound] = bundled + [system, silent]

	public static func named(_ id: String) -> PushSound? {
		all.first { $0.id == id }
	}
}

/// Which sound each kind of notification plays, keyed by Mastodon's
/// `notification_type`. Kinds left unset play their default.
public struct PushSoundChoices: Codable, Equatable, Sendable {
	public var byKind: [String: String]

	public init(byKind: [String: String] = [:]) {
		self.byKind = byKind
	}

	/// A different sound per kind out of the box, so they can be told
	/// apart without looking.
	public static let defaults: [String: String] = [
		"mention": "salient",
		"quote": "just-maybe",
		"status": "bubbling-up",
		"reblog": "wind-up-1",
		"favourite": "cheerful",
		"follow": "appointed",
		"follow_request": "come-here",
		"poll": "checked-off",
		"update": "for-sure",
	]

	/// A choice naming a sound the app no longer has plays the kind's
	/// default instead.
	public func sound(for kind: String) -> PushSound {
		if let id = byKind[kind], let sound = PushSound.named(id) {
			return sound
		}
		return PushSound.named(Self.defaults[kind] ?? "") ?? .system
	}

	public mutating func set(_ sound: PushSound, for kind: String) {
		byKind[kind] = sound.id
	}
}
