import UIKit

/// The tap that says "done": a favourite, boost, bookmark or post went
/// through. Fired where the action finishes. Follows the system haptics
/// setting.
@MainActor
enum Haptics {
	static func confirmed() {
		UIImpactFeedbackGenerator(style: .medium).impactOccurred()
	}
}
