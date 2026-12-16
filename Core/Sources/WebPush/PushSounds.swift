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

	/// The app's own, from Kenney's Interface Sounds (CC0).
	public static let bundled: [PushSound] = [
		PushSound(id: "chime-1", name: "Chime 1"),
		PushSound(id: "chime-2", name: "Chime 2"),
		PushSound(id: "chime-3", name: "Chime 3"),
		PushSound(id: "chime-4", name: "Chime 4"),
		PushSound(id: "glass", name: "Glass"),
		PushSound(id: "glass-long", name: "Glass, long"),
		PushSound(id: "bong", name: "Bong"),
		PushSound(id: "pluck-1", name: "Pluck 1"),
		PushSound(id: "pluck-2", name: "Pluck 2"),
		PushSound(id: "drop-1", name: "Drop 1"),
		PushSound(id: "drop-2", name: "Drop 2"),
		PushSound(id: "question-1", name: "Question 1"),
		PushSound(id: "question-2", name: "Question 2"),
		PushSound(id: "rise-1", name: "Rise 1"),
		PushSound(id: "rise-2", name: "Rise 2"),
		PushSound(id: "fall", name: "Fall"),
		PushSound(id: "select-long", name: "Select, long"),
		PushSound(id: "switch", name: "Switch"),
		PushSound(id: "open", name: "Open"),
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
		"mention": "chime-2",
		"quote": "chime-3",
		"status": "drop-1",
		"reblog": "pluck-2",
		"favourite": "glass",
		"follow": "bong",
		"follow_request": "question-1",
		"poll": "rise-1",
		"update": "switch",
	]

	public func sound(for kind: String) -> PushSound {
		let id = byKind[kind] ?? Self.defaults[kind] ?? PushSound.system.id
		return PushSound.named(id) ?? .system
	}

	public mutating func set(_ sound: PushSound, for kind: String) {
		byKind[kind] = sound.id
	}
}
