import MastodonAPI
import PhotosUI
import SwiftUI
import UIKit

/// Turns a picked photo into a file the server takes: JPEG, upright, and
/// no larger than it needs to be. Photos from the camera are HEIC, which
/// browsers can't show.
enum PictureFile {
	/// Pixels a post's picture keeps (Mastodon shrinks anything larger).
	static let postPixels: CGFloat = 8_000_000
	/// Profile pictures and headers have a 2 MB limit and are shown small.
	static let avatarPixels: CGFloat = 1_000_000
	static let headerPixels: CGFloat = 1_500_000

	/// Loads and converts the picked photos, in order, skipping any that
	/// can't be read.
	static func load(_ items: [PhotosPickerItem], maxPixels: CGFloat, name: String) async -> [FileUpload] {
		var files: [FileUpload] = []
		for (index, item) in items.enumerated() {
			guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
			let filename = items.count == 1 ? name : "\(name)-\(index + 1)"
			let file = await Task.detached(priority: .userInitiated) {
				make(from: data, name: filename, maxPixels: maxPixels)
			}.value
			if let file {
				files.append(file)
			}
		}
		return files
	}

	/// A JPEG of the picture, scaled down to `maxPixels` if it's larger.
	nonisolated static func make(from data: Data, name: String, maxPixels: CGFloat) -> FileUpload? {
		guard let image = UIImage(data: data) else { return nil }
		let width = image.size.width * image.scale
		let height = image.size.height * image.scale
		guard width > 0, height > 0 else { return nil }
		let factor = min(1, (maxPixels / (width * height)).squareRoot())
		let size = CGSize(width: (width * factor).rounded(), height: (height * factor).rounded())
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		format.opaque = true
		let rendered = UIGraphicsImageRenderer(size: size, format: format).image { context in
			UIColor.white.setFill()
			context.fill(CGRect(origin: .zero, size: size))
			image.draw(in: CGRect(origin: .zero, size: size))
		}
		guard let jpeg = rendered.jpegData(compressionQuality: 0.85) else { return nil }
		return FileUpload(data: jpeg, filename: "\(name).jpg", mimeType: "image/jpeg")
	}
}

/// A picture from memory, decoded once. Decorative: what it shows is said
/// by its description.
struct LocalPicture: View {
	let data: Data
	var size: CGFloat = 64
	@State private var image: UIImage?

	var body: some View {
		Group {
			if let image {
				Image(uiImage: image)
					.resizable()
					.scaledToFill()
			} else {
				Color.secondary.opacity(0.2)
			}
		}
		.frame(width: size, height: size)
		.clipShape(RoundedRectangle(cornerRadius: 8))
		.accessibilityHidden(true)
		.task(id: data) {
			image = UIImage(data: data)
		}
	}
}
