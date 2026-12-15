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
}
