import Foundation

/// How the signed-in account and another one are connected.
public struct Relationship: Codable, Hashable, Sendable {
	/// The other account's id.
	public var id: String
	public var following: Bool?
	public var followedBy: Bool?
	/// A follow request to them is waiting.
	public var requested: Bool?
}

/// The unread count of notifications.
struct UnreadCount: Codable {
	var count: Int
}
