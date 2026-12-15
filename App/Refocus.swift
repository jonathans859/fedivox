import SwiftUI

/// Moves VoiceOver off a post and straight back onto it. VoiceOver keeps an
/// element's actions until focus lands on it again, so after Favourite turns
/// into Remove favourite this is what makes the rotor show it. Set by each
/// list of posts, which owns the focus state; `id` is the post's id.
struct RefocusAction: Sendable {
	let run: @MainActor @Sendable (String) -> Void

	@MainActor func callAsFunction(_ id: String) {
		run(id)
	}
}

extension EnvironmentValues {
	@Entry var refocusPost: RefocusAction? = nil
}

extension RefocusAction {
	/// Off, a moment, back on: VoiceOver re-reads the post and fetches its
	/// actions again.
	@MainActor static func toggling(_ set: @escaping @MainActor @Sendable (String?) -> Void) -> RefocusAction {
		RefocusAction { id in
			Task { @MainActor in
				set(nil)
				try? await Task.sleep(for: .milliseconds(100))
				set(id)
			}
		}
	}
}
