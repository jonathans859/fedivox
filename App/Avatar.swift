import SwiftUI

/// A round profile picture, or a silhouette when there's none (or while it
/// loads). No letter: text in a picture can't follow the text size. Decorative: the name is always written next to it.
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
			// Opaque, so a profile's header doesn't show through.
			Circle().fill(Color(uiColor: .systemBackground))
			Circle().fill(Color.accentColor.opacity(0.2))
			Image(systemName: "person.fill")
				.resizable()
				.scaledToFit()
				.frame(width: size * 0.5, height: size * 0.5)
				.foregroundStyle(Color.accentColor)
		}
	}
}
