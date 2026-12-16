import ClientModel
import SwiftUI
import UIKit

/// While a shortcut is being recorded, the app's own shortcuts stand
/// aside so the keys reach the recorder.
@MainActor
@Observable
final class ShortcutRecording {
	var isRecording = false
}

/// Settings › Keyboard: every action with its shortcut. Activating a row
/// records a new one; Clear and Reset to default are actions on it.
struct KeyboardSettingsView: View {
	@Bindable var settings: AppSettings
	@State private var recording: ShortcutAction?
	@State private var confirmingReset = false
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	var body: some View {
		Form {
			Section {
				Text("Posts")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				ForEach(ShortcutAction.postActions, id: \.self, content: row)
			}
			Section {
				Text("Anywhere")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				ForEach(ShortcutAction.allCases.filter { $0.scope == .app }, id: \.self, content: row)
			}
			Section {
				Text("Fixed")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				Text("Command-1 to Command-9 switch tabs, Shift-Command-P opens My profile and Command-Comma opens Settings.")
			}
			Section {
				Button("Reset all to defaults", role: .destructive) {
					confirmingReset = true
				}
				.foregroundStyle(Color.destructive)
				.disabled(settings.shortcuts == .default)
			}
		}
		.navigationTitle("Keyboard")
		.navigationBarTitleDisplayMode(.inline)
		.sheet(item: $recording) { action in
			ShortcutRecorder(action: action, shortcuts: settings.shortcuts) { chord in
				let moved = settings.shortcuts.assign(chord, to: action)
				if let moved {
					AccessibilityNotification.Announcement("\(moved.name) has no shortcut now.").post()
				}
			}
		}
		.confirmationDialog("Reset every shortcut?", isPresented: $confirmingReset, titleVisibility: .visible) {
			Button("Reset all", role: .destructive) {
				settings.shortcuts = .default
			}
		}
	}

	private func row(_ action: ShortcutAction) -> some View {
		let chord = settings.shortcuts.chord(for: action)
		return Button {
			recording = action
		} label: {
			LabeledContent(action.name) {
				Text(chord?.symbols ?? "None")
					.foregroundStyle(.primary)
			}
			.foregroundStyle(.primary)
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(action.name)
		.accessibilityValue(chord?.spoken ?? "None")
		.accessibilityHint("Records a new shortcut.")
		// Listed in reverse: Reset to default, then Clear.
		.accessibilityActions {
			if chord != nil {
				Button("Clear") { clear(action) }
			}
			if !settings.shortcuts.isDefault(action) {
				Button("Reset to default") { reset(action) }
			}
		}
		.contextMenu {
			if !voiceOverEnabled {
				if !settings.shortcuts.isDefault(action) {
					Button("Reset to default") { reset(action) }
				}
				if chord != nil {
					Button("Clear") { clear(action) }
				}
			}
		}
	}

	private func clear(_ action: ShortcutAction) {
		settings.shortcuts.clear(action)
		AccessibilityNotification.Announcement("\(action.name) has no shortcut now.").post()
	}

	private func reset(_ action: ShortcutAction) {
		let moved = settings.shortcuts.reset(action)
		var said = "\(action.name) is \(settings.shortcuts.chord(for: action)?.spoken ?? "without a shortcut") again."
		if let moved {
			said += " \(moved.name) has no shortcut now."
		}
		AccessibilityNotification.Announcement(said).post()
	}
}

extension ShortcutAction: @retroactive Identifiable {
	public var id: String { rawValue }
}

/// Waits for a key with its modifiers, says what it heard and whether it
/// can be used, and saves it on Done. Escape on its own cancels.
private struct ShortcutRecorder: View {
	let action: ShortcutAction
	let shortcuts: ShortcutMap
	let save: (KeyChord) -> Void
	@State private var chord: KeyChord?
	@Environment(\.dismiss) private var dismiss
	@Environment(ShortcutRecording.self) private var recording: ShortcutRecording?

	var body: some View {
		NavigationStack {
			Form {
				Text("Press the keys for \(action.name), like Shift-Command-R.")
				LabeledContent("Pressed") {
					Text(chord?.spoken ?? "Nothing yet")
						.foregroundStyle(.primary)
				}
				if let note {
					Text(note)
				}
			}
			.background {
				KeyCapture { pressed in
					if pressed == KeyChord("escape") {
						dismiss()
						return
					}
					chord = pressed
					AccessibilityNotification.Announcement([pressed.spoken, note].compactMap { $0 }.joined(separator: ". ")).post()
				}
				.frame(width: 0, height: 0)
				.accessibilityHidden(true)
			}
			.navigationTitle(action.name)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Save") {
						if let chord {
							save(chord)
						}
						dismiss()
					}
					.disabled(chord == nil || problem != nil)
				}
			}
		}
		.onAppear { recording?.isRecording = true }
		.onDisappear { recording?.isRecording = false }
	}

	private var problem: String? {
		chord.flatMap(shortcuts.problem(with:))
	}

	/// Why it can't be used, or whose it is now.
	private var note: String? {
		guard let chord else { return nil }
		if let problem {
			return problem
		}
		if let owner = shortcuts.action(for: chord), owner != action {
			return "It's \(owner.name)'s now; saving moves it here."
		}
		return nil
	}
}

/// A view that takes the keyboard and reports each key pressed with its
/// modifiers. Modifier keys alone are ignored.
private struct KeyCapture: UIViewRepresentable {
	let pressed: (KeyChord) -> Void

	func makeUIView(context: Context) -> CaptureView {
		let view = CaptureView()
		view.pressed = pressed
		return view
	}

	func updateUIView(_ view: CaptureView, context: Context) {
		view.pressed = pressed
		if view.window != nil, !view.isFirstResponder {
			view.becomeFirstResponder()
		}
	}

	final class CaptureView: UIView {
		var pressed: ((KeyChord) -> Void)?

		override var canBecomeFirstResponder: Bool { true }

		override func didMoveToWindow() {
			super.didMoveToWindow()
			if window != nil {
				// After the sheet has settled, or the request is ignored.
				DispatchQueue.main.async { [weak self] in
					self?.becomeFirstResponder()
				}
			}
		}

		override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
			var handled = false
			for press in presses {
				if let key = press.key, let chord = Self.chord(for: key) {
					pressed?(chord)
					handled = true
				}
			}
			if !handled {
				super.pressesBegan(presses, with: event)
			}
		}

		private static let special: [UIKeyboardHIDUsage: String] = [
			.keyboardReturnOrEnter: "return",
			.keypadEnter: "return",
			.keyboardEscape: "escape",
			.keyboardDeleteOrBackspace: "delete",
			.keyboardTab: "tab",
			.keyboardSpacebar: "space",
			.keyboardUpArrow: "up",
			.keyboardDownArrow: "down",
			.keyboardLeftArrow: "left",
			.keyboardRightArrow: "right",
			.keyboardHome: "home",
			.keyboardEnd: "end",
			.keyboardPageUp: "pageUp",
			.keyboardPageDown: "pageDown",
		]

		private static func chord(for key: UIKey) -> KeyChord? {
			var modifiers: KeyModifiers = []
			if key.modifierFlags.contains(.command) { modifiers.insert(.command) }
			if key.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
			if key.modifierFlags.contains(.alternate) { modifiers.insert(.option) }
			if key.modifierFlags.contains(.control) { modifiers.insert(.control) }
			let code = key.keyCode.rawValue
			let name: String
			if let special = special[key.keyCode] {
				name = special
			} else if (UIKeyboardHIDUsage.keyboardA.rawValue...UIKeyboardHIDUsage.keyboardZ.rawValue).contains(code) {
				// Letters by position, so Shift or Option don't change them.
				name = String(Character(Unicode.Scalar(UInt8(97 + code - UIKeyboardHIDUsage.keyboardA.rawValue))))
			} else if (UIKeyboardHIDUsage.keyboard1.rawValue...UIKeyboardHIDUsage.keyboard9.rawValue).contains(code) {
				name = "\(code - UIKeyboardHIDUsage.keyboard1.rawValue + 1)"
			} else if key.keyCode == .keyboard0 {
				name = "0"
			} else {
				let characters = key.charactersIgnoringModifiers
				guard characters.count == 1, let character = characters.first, !character.isWhitespace, !character.isNewline else {
					return nil
				}
				name = String(character)
			}
			return KeyChord(name, modifiers)
		}
	}
}
