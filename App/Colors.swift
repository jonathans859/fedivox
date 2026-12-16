import SwiftUI
import UIKit

extension Color {
	/// Grey for secondary text (handles, times, counts). The system's
	/// `.secondary` is about 3.4:1 on white and fails the contrast audit;
	/// these pass AA in both appearances (about 6:1 light, 9:1 dark) and
	/// still read as secondary next to primary text.
	static let subtle = Color(uiColor: UIColor { traits in
		traits.userInterfaceStyle == .dark
			? UIColor(red: 0.68, green: 0.68, blue: 0.70, alpha: 1)
			: UIColor(red: 0.39, green: 0.39, blue: 0.40, alpha: 1)
	})

	/// A favourited post's star. System orange is about 2:1 on white and
	/// fails the contrast audit; these are Apple's Increase Contrast oranges.
	static let favourited = adaptive(light: (0xC9, 0x34, 0x00), dark: (0xFF, 0xB3, 0x40))
	/// A boosted post's arrows, and a verified link's seal.
	static let boosted = adaptive(light: (0x24, 0x8A, 0x3D), dark: (0x30, 0xDB, 0x5B))
	/// Destructive buttons in lists ("Sign out"). System red is about
	/// 3.6:1 on white: a near miss in the audit.
	static let destructive = adaptive(light: (0xD7, 0x00, 0x15), dark: (0xFF, 0x69, 0x61))

	private static func adaptive(light: (Int, Int, Int), dark: (Int, Int, Int)) -> Color {
		func color(_ rgb: (Int, Int, Int)) -> UIColor {
			UIColor(red: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255, blue: CGFloat(rgb.2) / 255, alpha: 1)
		}
		return Color(uiColor: UIColor { traits in
			traits.userInterfaceStyle == .dark ? color(dark) : color(light)
		})
	}
}
