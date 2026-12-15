import Foundation

/// The thread around a post, from `GET /api/v1/statuses/:id/context`.
public struct StatusContext: Codable, Hashable, Sendable {
	/// The posts it replies to, oldest first.
	public var ancestors: [Status]
	/// Replies to it and to those replies, in thread order.
	public var descendants: [Status]

	public init(ancestors: [Status], descendants: [Status]) {
		self.ancestors = ancestors
		self.descendants = descendants
	}
}
