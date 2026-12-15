import Foundation

public struct MediaAttachment: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var type: Kind
	@LenientURL public var url: URL?
	@LenientURL public var previewURL: URL?
	/// The original on another server, for media from remote posts.
	@LenientURL public var remoteURL: URL?
	/// The alt text. Nil or empty when the author didn't write any.
	public var description: String?
	public var blurhash: String?
	public var meta: Meta?

	enum CodingKeys: String, CodingKey {
		case id, type, url
		case previewURL = "previewUrl"
		case remoteURL = "remoteUrl"
		case description, blurhash, meta
	}

	public struct Kind: RawRepresentable, Codable, Hashable, Sendable {
		public var rawValue: String

		public init(rawValue: String) {
			self.rawValue = rawValue
		}

		public static let image = Kind(rawValue: "image")
		/// A short silent looping video (what other apps call a GIF).
		public static let gifv = Kind(rawValue: "gifv")
		public static let video = Kind(rawValue: "video")
		public static let audio = Kind(rawValue: "audio")
		public static let unknown = Kind(rawValue: "unknown")
	}

	/// Only the parts worth reading out. Everything in here is optional because
	/// servers fill it in differently, or not at all.
	public struct Meta: Codable, Hashable, Sendable {
		public var original: Dimensions?

		public struct Dimensions: Codable, Hashable, Sendable {
			public var width: Int?
			public var height: Int?
			/// Seconds, for video, gifv and audio.
			public var duration: Double?
		}
	}
}
