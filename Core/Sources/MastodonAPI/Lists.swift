import Foundation

extension MastodonClient {
	public func createList(title: String, repliesPolicy: MastodonList.RepliesPolicy, exclusive: Bool) async throws -> MastodonList {
		try await postForm("/api/v1/lists", fields: Self.listFields(title, repliesPolicy, exclusive))
	}

	public func updateList(id: String, title: String, repliesPolicy: MastodonList.RepliesPolicy, exclusive: Bool) async throws -> MastodonList {
		try await postForm("/api/v1/lists/\(Self.pathComponent(id))", fields: Self.listFields(title, repliesPolicy, exclusive), method: .put)
	}

	public func deleteList(id: String) async throws {
		let _: EmptyResponse = try await postForm("/api/v1/lists/\(Self.pathComponent(id))", fields: [], method: .delete)
	}

	/// Everyone on a list (`limit=0` asks for all of them at once).
	public func listMembers(id: String) async throws -> [Account] {
		try await get("/api/v1/lists/\(Self.pathComponent(id))/accounts", query: [URLQueryItem(name: "limit", value: "0")])
	}

	/// Adds people to a list. The server only takes people you follow.
	public func addToList(id: String, accountIDs: [String]) async throws {
		let _: EmptyResponse = try await postForm("/api/v1/lists/\(Self.pathComponent(id))/accounts", fields: accountIDs.map { ("account_ids[]", $0) })
	}

	public func removeFromList(id: String, accountIDs: [String]) async throws {
		let _: EmptyResponse = try await postForm("/api/v1/lists/\(Self.pathComponent(id))/accounts", fields: accountIDs.map { ("account_ids[]", $0) }, method: .delete)
	}

	/// Your lists that have this person on them.
	public func lists(containing accountID: String) async throws -> [MastodonList] {
		try await get("/api/v1/accounts/\(Self.pathComponent(accountID))/lists")
	}

	/// People you follow whose name or handle matches, for adding to a list.
	public func searchFollowing(_ query: String, limit: Int = 20) async throws -> [Account] {
		try await get("/api/v1/accounts/search", query: [
			URLQueryItem(name: "q", value: query),
			URLQueryItem(name: "following", value: "true"),
			URLQueryItem(name: "limit", value: String(limit)),
		])
	}

	static func listFields(_ title: String, _ repliesPolicy: MastodonList.RepliesPolicy, _ exclusive: Bool) -> [(String, String)] {
		[("title", title), ("replies_policy", repliesPolicy.rawValue), ("exclusive", exclusive ? "true" : "false")]
	}
}
