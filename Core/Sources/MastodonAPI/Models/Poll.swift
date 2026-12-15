import Foundation

public struct Poll: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	/// Nil for a poll that never ends.
	public var expiresAt: Date?
	public var expired: Bool
	/// Whether more than one option can be chosen.
	public var multiple: Bool
	/// Votes over all options. With `multiple`, one person can cast several.
	public var votesCount: Int
	/// People who voted. Nil for single-choice polls on some servers.
	public var votersCount: Int?
	public var options: [Option]
	public var emojis: [CustomEmoji]
	/// Only present with a login.
	public var voted: Bool?
	/// Indexes into `options`. Only present with a login.
	public var ownVotes: [Int]?

	public struct Option: Codable, Hashable, Sendable {
		public var title: String
		/// Nil while the results are hidden until the poll ends.
		public var votesCount: Int?
	}
}
