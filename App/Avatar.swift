import SwiftUI

/// A round profile picture, or the name's first letter when there's none
/// (or while it loads). Decorative: the name is always written next to it.
struct Avatar: View {
	let url: URL?
	let initial: String
	var size: CGFloat = 44

	var body: some View {
		Group {
			if let url {
				AsyncImage(url: url) { phase in
					if let image = phase.image {
						image.resizable().scaledToFill()
					} else {
						placeholder
					}
				}
			} else {
				placeholder
			}
		}
		.frame(width: size, height: size)
		.clipShape(Circle())
		.accessibilityHidden(true)
	}

	private var placeholder: some View {
		ZStack {
			Circle().fill(Color.accentColor.opacity(0.2))
			Text(initial)
				.font(.system(size: size * 0.45, weight: .semibold))
				.foregroundStyle(Color.accentColor)
		}
	}
}
