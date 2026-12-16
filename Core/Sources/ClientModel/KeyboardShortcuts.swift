import Foundation

/// Modifier keys of a shortcut.
public struct KeyModifiers: OptionSet, Sendable, Hashable, Codable {
	public let rawValue: Int
	public init(rawValue: Int) { self.rawValue = rawValue }

	public static let control = KeyModifiers(rawValue: 1 << 0)
	public static let option = KeyModifiers(rawValue: 1 << 1)
	public static let shift = KeyModifiers(rawValue: 1 << 2)
	public static let command = KeyModifiers(rawValue: 1 << 3)

	/// Apple's order: Control, Option, Shift, Command.
	static let ordered: [(KeyModifiers, name: String, symbol: String)] = [
		(.control, "Control", "⌃"),
		(.option, "Option", "⌥"),
		(.shift, "Shift", "⇧"),
		(.command, "Command", "⌘"),
	]
}

/// A key with its modifiers, like Shift-Command-F.
public struct KeyChord: Sendable, Hashable, Codable {
	/// A lowercased character ("f", "/", "1"), or one of `specialKeys`.
	public let key: String
	public let modifiers: KeyModifiers

	public init(_ key: String, _ modifiers: KeyModifiers = []) {
		self.key = Self.specialKeys[key] == nil ? key.lowercased() : key
		self.modifiers = modifiers
	}

	/// Keys that aren't a character, with their spoken names.
	public static let specialKeys: [String: String] = [
		"return": "Return",
		"escape": "Escape",
		"delete": "Delete",
		"tab": "Tab",
		"space": "Space",
		"up": "Up Arrow",
		"down": "Down Arrow",
		"left": "Left Arrow",
		"right": "Right Arrow",
		"home": "Home",
		"end": "End",
		"pageUp": "Page Up",
		"pageDown": "Page Down",
	]

	private static let keySymbols: [String: String] = [
		"return": "↩", "escape": "⎋", "delete": "⌫", "tab": "⇥", "space": "Space",
		"up": "↑", "down": "↓", "left": "←", "right": "→",
		"home": "↖", "end": "↘", "pageUp": "⇞", "pageDown": "⇟",
	]

	/// Spoken names for punctuation, which VoiceOver may skip on its own.
	private static let characterNames: [String: String] = [
		"/": "Slash", "\\": "Backslash", ",": "Comma", ".": "Period", ";": "Semicolon",
		"'": "Apostrophe", "[": "Left Bracket", "]": "Right Bracket", "-": "Minus",
		"=": "Equals", "`": "Grave Accent",
	]

	/// "Shift-Command-F", for VoiceOver and the settings list.
	public var spoken: String {
		let names = KeyModifiers.ordered.filter { modifiers.contains($0.0) }.map(\.name)
		return (names + [keyName]).joined(separator: "-")
	}

	/// "⇧⌘F", as menus show it.
	public var symbols: String {
		let marks = KeyModifiers.ordered.filter { modifiers.contains($0.0) }.map(\.symbol).joined()
		return marks + (Self.keySymbols[key] ?? key.uppercased())
	}

	private var keyName: String {
		Self.specialKeys[key] ?? Self.characterNames[key] ?? key.uppercased()
	}

	/// Why this can't be a shortcut, as a sentence; nil when it can.
	public var problem: String? {
		if modifiers.contains(.control), modifiers.contains(.option) {
			return "VoiceOver uses Control-Option, so pick other modifier keys."
		}
		let strong = modifiers.intersection([.command, .option, .control])
		if strong.isEmpty, !(key == "return" && modifiers == .shift) {
			return "Add Command, Option or Control, so typing doesn't set it off."
		}
		if let use = Self.systemChords[self] {
			return "\(spoken) is taken by the system for \(use)."
		}
		return nil
	}

	/// Chords the system keeps for itself, or that its standard menu
	/// commands take before the app sees them.
	static let systemChords: [KeyChord: String] = [
		KeyChord("a", .command): "Select All",
		KeyChord("c", .command): "Copy",
		KeyChord("v", .command): "Paste",
		KeyChord("x", .command): "Cut",
		KeyChord("z", .command): "Undo",
		KeyChord("z", [.shift, .command]): "Redo",
		KeyChord("b", .command): "Bold",
		KeyChord("i", .command): "Italic",
		KeyChord("u", .command): "Underline",
		KeyChord("h", .command): "the Home Screen",
		KeyChord("space", .command): "Spotlight",
		KeyChord("tab", .command): "switching apps",
		KeyChord("3", [.shift, .command]): "screenshots",
		KeyChord("4", [.shift, .command]): "screenshots",
		KeyChord("5", [.shift, .command]): "screenshots",
	]
}

/// What a shortcut does: something to the current post, or anywhere in
/// the app.
public enum ShortcutAction: String, Sendable, Hashable, Codable, CaseIterable {
	case reply
	case boost
	case quote
	case favourite
	case bookmark
	case viewProfile
	case viewThread
	case viewDetails
	case openLinks
	case openInBrowser
	case copyLink
	case newPost
	case refresh
	case search

	public enum Scope: Sendable {
		/// Acts on the post VoiceOver is on.
		case post
		case app
	}

	public var scope: Scope {
		switch self {
		case .newPost, .refresh, .search: .app
		default: .post
		}
	}

	public var name: String {
		switch self {
		case .reply: "Reply"
		case .boost: "Boost"
		case .quote: "Quote"
		case .favourite: "Favourite"
		case .bookmark: "Bookmark"
		case .viewProfile: "View profile"
		case .viewThread: "View thread"
		case .viewDetails: "View details"
		case .openLinks: "Open links"
		case .openInBrowser: "Open in browser"
		case .copyLink: "Copy link"
		case .newPost: "New post"
		case .refresh: "Refresh"
		case .search: "Search"
		}
	}

	/// Close to Fedra for Windows, with Command for Ctrl as Fedra does on
	/// the Mac, and away from the system's own chords.
	public var defaultChord: KeyChord? {
		switch self {
		case .reply: KeyChord("r", .command)
		case .boost: KeyChord("b", [.shift, .command])
		case .quote: KeyChord("q", [.option, .command])
		case .favourite: KeyChord("f", [.shift, .command])
		case .bookmark: KeyChord("k", [.shift, .command])
		case .viewProfile: KeyChord("p", .command)
		case .viewThread: KeyChord("return", .option)
		case .viewDetails: KeyChord("return", .shift)
		case .openLinks: KeyChord("l", .command)
		case .openInBrowser: KeyChord("o", [.shift, .command])
		case .copyLink: KeyChord("c", [.shift, .command])
		case .newPost: KeyChord("n", .command)
		case .refresh: KeyChord("r", [.option, .command])
		case .search: KeyChord("/", .command)
		}
	}
}

/// Every action's shortcut: the defaults, with the person's changes.
public struct ShortcutMap: Sendable, Hashable, Codable {
	/// Changed shortcuts by action; nil means none.
	private var changes: [String: KeyChord?]

	public init() {
		changes = [:]
	}

	public static let `default` = ShortcutMap()

	/// Fixed shortcuts that can't be given to an action.
	public static let fixed: [KeyChord: String] = {
		var fixed: [KeyChord: String] = [
			KeyChord(",", .command): "Settings",
			KeyChord("p", [.shift, .command]): "My profile",
		]
		for number in 1...9 {
			fixed[KeyChord("\(number)", .command)] = "switching tabs"
		}
		return fixed
	}()

	public func chord(for action: ShortcutAction) -> KeyChord? {
		if let changed = changes[action.rawValue] {
			return changed
		}
		return action.defaultChord
	}

	public func action(for chord: KeyChord) -> ShortcutAction? {
		ShortcutAction.allCases.first { self.chord(for: $0) == chord }
	}

	public func isDefault(_ action: ShortcutAction) -> Bool {
		chord(for: action) == action.defaultChord
	}

	/// Why the chord can't go to the action; nil when it can. Taken by
	/// another action isn't a problem: assigning moves it.
	public func problem(with chord: KeyChord) -> String? {
		if let problem = chord.problem {
			return problem
		}
		if let use = Self.fixed[chord] {
			return "\(chord.spoken) is kept for \(use)."
		}
		return nil
	}

	/// Gives the chord to the action. The action that had it loses it, and
	/// is returned so the change can be said.
	@discardableResult
	public mutating func assign(_ chord: KeyChord, to action: ShortcutAction) -> ShortcutAction? {
		let previous = self.action(for: chord).flatMap { $0 == action ? nil : $0 }
		if let previous {
			set(nil, for: previous)
		}
		set(chord, for: action)
		return previous
	}

	public mutating func clear(_ action: ShortcutAction) {
		set(nil, for: action)
	}

	/// Back to the default, unless another action has that chord now: then
	/// it moves back too.
	@discardableResult
	public mutating func reset(_ action: ShortcutAction) -> ShortcutAction? {
		guard let chord = action.defaultChord else {
			set(nil, for: action)
			return nil
		}
		return assign(chord, to: action)
	}

	private mutating func set(_ chord: KeyChord?, for action: ShortcutAction) {
		if chord == action.defaultChord {
			changes[action.rawValue] = nil
		} else {
			changes[action.rawValue] = .some(chord)
		}
	}
}
