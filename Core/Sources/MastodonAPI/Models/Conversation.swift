import Foundation

/// A private conversation: posts only you and the people in it can see,
/// grouped by thread. `accounts` are the others, never you.
public struct Conversation: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var unread: Bool
	public var accounts: [Account]
	/// The newest post. Missing when it was deleted.
	public var lastStatus: Status?

	public init(id: String, unread: Bool, accounts: [Account], lastStatus: Status?) {
		self.id = id
		self.unread = unread
		self.accounts = accounts
		self.lastStatus = lastStatus
	}

	enum CodingKeys: String, CodingKey {
		case id, unread, accounts, lastStatus
	}

	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(String.self, forKey: .id)
		unread = try container.decodeIfPresent(Bool.self, forKey: .unread) ?? false
		accounts = try container.decodeIfPresent([Account].self, forKey: .accounts) ?? []
		lastStatus = try container.decodeIfPresent(Status.self, forKey: .lastStatus)
	}
}
