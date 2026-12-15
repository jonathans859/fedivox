import Foundation

/// How the signed-in account and another one are connected.
public struct Relationship: Codable, Hashable, Sendable {
	/// The other account's id.
	public var id: String
	public var following: Bool?
	public var followedBy: Bool?
	/// A follow request to them is waiting.
	public var requested: Bool?
	/// Their boosts show in your home timeline.
	public var showingReblogs: Bool?
	/// You get a notification when they post.
	public var notifying: Bool?
	public var blocking: Bool?
	public var blockedBy: Bool?
	public var muting: Bool?
	/// Muting them also hides their notifications.
	public var mutingNotifications: Bool?
	/// They asked to follow you.
	public var requestedBy: Bool?
	/// You block their whole server.
	public var domainBlocking: Bool?

	public init(
		id: String,
		following: Bool? = nil,
		followedBy: Bool? = nil,
		requested: Bool? = nil,
		showingReblogs: Bool? = nil,
		notifying: Bool? = nil,
		blocking: Bool? = nil,
		blockedBy: Bool? = nil,
		muting: Bool? = nil,
		mutingNotifications: Bool? = nil,
		requestedBy: Bool? = nil,
		domainBlocking: Bool? = nil
	) {
		self.id = id
		self.following = following
		self.followedBy = followedBy
		self.requested = requested
		self.showingReblogs = showingReblogs
		self.notifying = notifying
		self.blocking = blocking
		self.blockedBy = blockedBy
		self.muting = muting
		self.mutingNotifications = mutingNotifications
		self.requestedBy = requestedBy
		self.domainBlocking = domainBlocking
	}
}

/// The unread count of notifications.
struct UnreadCount: Codable {
	var count: Int
}
