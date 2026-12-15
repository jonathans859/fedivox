import Foundation

/// A hashtag someone features on their profile.
public struct FeaturedTag: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	/// Without the leading `#`.
	public var name: String
	@LenientURL public var url: URL?
	/// How many of their posts use it. Some versions send it as a string.
	public var statusesCount: Int
	public var lastStatusAt: Date?

	enum CodingKeys: String, CodingKey {
		case id, name, url, statusesCount, lastStatusAt
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		id = try container.decode(String.self, forKey: .id)
		name = try container.decode(String.self, forKey: .name)
		_url = try container.decode(LenientURL.self, forKey: .url)
		if let count = try? container.decode(Int.self, forKey: .statusesCount) {
			statusesCount = count
		} else {
			statusesCount = (try? container.decode(String.self, forKey: .statusesCount)).flatMap { Int($0) } ?? 0
		}
		lastStatusAt = try? container.decodeIfPresent(Date.self, forKey: .lastStatusAt)
	}
}

/// What `GET /api/v2/search` finds. Only accounts are read for now.
public struct SearchResults: Decodable, Sendable {
	public var accounts: [Account]
	public var statuses: [Status]
	public var hashtags: [Tag]

	public init(accounts: [Account] = [], statuses: [Status] = [], hashtags: [Tag] = []) {
		self.accounts = accounts
		self.statuses = statuses
		self.hashtags = hashtags
	}

	private enum CodingKeys: String, CodingKey {
		case accounts, statuses, hashtags
	}

	/// One odd entry is left out rather than failing the whole search, and
	/// a missing kind is an empty list.
	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		accounts = try container.decodeIfPresent(LossyArray<Account>.self, forKey: .accounts)?.elements ?? []
		statuses = try container.decodeIfPresent(LossyArray<Status>.self, forKey: .statuses)?.elements ?? []
		hashtags = try container.decodeIfPresent(LossyArray<Tag>.self, forKey: .hashtags)?.elements ?? []
	}
}

/// What to search for.
public enum SearchKind: String, Sendable, Hashable {
	case accounts
	case hashtags
	case statuses
}

/// Where a post from another server lives on its own server, for reading
/// what only that server knows: every boost and favourite, current counts.
/// Only Mastodon-style post addresses (`/users/<name>/statuses/<id>`) are
/// recognised, since only those servers answer the same API.
public struct OriginPost: Hashable, Sendable {
	/// The post's server, like `https://mastodon.social`.
	public var server: URL
	/// The post's id on that server.
	public var id: String

	public init?(uri: String, localServer: URL) {
		guard let url = URL(string: uri), url.scheme == "https", let host = url.host?.lowercased(),
			host != localServer.host?.lowercased()
		else { return nil }
		let parts = url.path.split(separator: "/")
		guard parts.count == 4, parts[0] == "users", parts[2] == "statuses", parts[3].allSatisfy(\.isNumber),
			let server = URL(string: "https://\(host)")
		else { return nil }
		self.server = server
		id = String(parts[3])
	}
}
