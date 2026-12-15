import Foundation

/// Where someone stopped reading a timeline, kept on the server so every app
/// they use can pick up from the same post.
public struct Marker: Codable, Hashable, Sendable {
	/// The newest post they've read.
	public var lastReadID: String
	/// Goes up with every save; the server answers 409 to a stale save.
	public var version: Int
	public var updatedAt: Date

	enum CodingKeys: String, CodingKey {
		case lastReadID = "lastReadId"
		case version, updatedAt
	}
}

/// The timelines the server keeps a marker for.
public enum MarkerTimeline: String, Sendable, Hashable, CaseIterable {
	case home
	case notifications
}
