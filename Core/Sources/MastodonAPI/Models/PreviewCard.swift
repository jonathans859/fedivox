import Foundation

/// The link preview the server made for the first link in a post.
public struct PreviewCard: Codable, Hashable, Sendable {
	@LenientURL public var url: URL?
	public var title: String
	public var description: String
	public var type: Kind
	public var providerName: String?
	/// Alt text for the preview image, when the linked page has one.
	public var imageDescription: String?

	public struct Kind: RawRepresentable, Codable, Hashable, Sendable {
		public var rawValue: String

		public init(rawValue: String) {
			self.rawValue = rawValue
		}

		public static let link = Kind(rawValue: "link")
		public static let photo = Kind(rawValue: "photo")
		public static let video = Kind(rawValue: "video")
	}
}
