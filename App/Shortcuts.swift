import ClientModel
import SwiftUI

/// A shortcut pressed for one post. Lists pass it to the post's row only;
/// `serial` makes the same shortcut pressed twice a new request.
struct PostCommand: Equatable {
	let target: String
	let action: ShortcutAction
	let serial: Int
}

extension PostCommand {
	/// The command for the post VoiceOver is on, after `previous`; nil, and
	/// a word to say so, when no post is.
	static func next(_ action: ShortcutAction, target: String?, after previous: PostCommand?) -> PostCommand? {
		guard let target else {
			AccessibilityNotification.Announcement("Move to a post first.").post()
			return nil
		}
		return PostCommand(target: target, action: action, serial: (previous?.serial ?? 0) + 1)
	}
}

extension EnvironmentValues {
	/// A shortcut for the post this row shows, when one was pressed.
	@Entry var postCommand: PostCommand? = nil
	/// False while a sheet such as the composer covers the screen, so the
	/// shortcuts of the screen beneath stay quiet.
	@Entry var shortcutsActive = true
	/// Which of your filters put the post in this row behind a warning.
	@Entry var filterWarning: String? = nil
}

extension KeyChord {
	/// The chord as SwiftUI takes it.
	var shortcut: KeyboardShortcut? {
		let key: KeyEquivalent
		switch self.key {
		case "return": key = .return
		case "escape": key = .escape
		case "delete": key = .delete
		case "tab": key = .tab
		case "space": key = .space
		case "up": key = .upArrow
		case "down": key = .downArrow
		case "left": key = .leftArrow
		case "right": key = .rightArrow
		case "home": key = .home
		case "end": key = .end
		case "pageUp": key = .pageUp
		case "pageDown": key = .pageDown
		default:
			guard self.key.count == 1, let character = self.key.first else { return nil }
			key = KeyEquivalent(character)
		}
		var events: EventModifiers = []
		if modifiers.contains(.command) { events.insert(.command) }
		if modifiers.contains(.shift) { events.insert(.shift) }
		if modifiers.contains(.option) { events.insert(.option) }
		if modifiers.contains(.control) { events.insert(.control) }
		return KeyboardShortcut(key, modifiers: events)
	}
}

/// Invisible buttons carrying the person's shortcuts for some actions.
/// Their titles show in the iPad's shortcut overlay (hold Command).
struct ShortcutButtons: View {
	let actions: [ShortcutAction]
	let run: (ShortcutAction) -> Void
	@Environment(AppSettings.self) private var settings: AppSettings?
	@Environment(\.shortcutsActive) private var active
	@Environment(ShortcutRecording.self) private var recording: ShortcutRecording?

	var body: some View {
		ZStack {
			ForEach(actions, id: \.self) { action in
				if let shortcut = (settings?.shortcuts ?? .default).chord(for: action)?.shortcut {
					Button(action.name) { run(action) }
						.keyboardShortcut(shortcut)
				}
			}
		}
		.disabled(!active || recording?.isRecording == true)
		.opacity(0)
		.frame(width: 0, height: 0)
		.accessibilityHidden(true)
	}
}

extension ShortcutAction {
	static var postActions: [ShortcutAction] { allCases.filter { $0.scope == .post } }
}
