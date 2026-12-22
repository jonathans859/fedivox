import SwiftUI

extension View {
	/// Takes the scroll bar away while VoiceOver runs. VoiceOver treats it as
	/// an element beside the list, and moving back from it lands on a row far
	/// from the one being read. Scrolling with three fingers still works.
	func scrollBarHiddenFromVoiceOver() -> some View {
		modifier(ScrollBarHiddenFromVoiceOver())
	}
}

private struct ScrollBarHiddenFromVoiceOver: ViewModifier {
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	func body(content: Content) -> some View {
		// Only the value changes, so turning VoiceOver on or off keeps the
		// list and its place.
		content.scrollIndicators(voiceOverEnabled ? .never : .automatic, axes: .vertical)
	}
}
