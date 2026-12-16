import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
struct ListManagementTests {
	private let server = URL(string: "https://example.social")!
	private let listsJSON = """
	[{"id":"2","title":"Swift","replies_policy":"list","exclusive":false},
	 {"id":"1","title":"Accessibility","replies_policy":"followed","exclusive":true}]
	"""

	private func body(_ transport: FakeTransport) async -> String {
		String(decoding: await transport.requests.last?.body ?? Data(), as: UTF8.self)
	}

	@Test func loadsSortedAndCreates() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/lists", json: listsJSON)
		await transport.respond(to: .post, "/api/v1/lists", json: #"{"id":"3","title":"Books","replies_policy":"none","exclusive":true}"#)
		let manager = ListManager(client: MastodonClient(instance: server, transport: transport))
		await manager.load()
		#expect(manager.lists.map(\.title) == ["Accessibility", "Swift"])
		#expect(manager.lists.first?.exclusive == true)
		var draft = ListDraft()
		#expect(await manager.save(draft) == "Give the list a name.")
		draft.title = " Books "
		draft.repliesPolicy = .none
		draft.exclusive = true
		#expect(await manager.save(draft) == nil)
		#expect(await body(transport) == "title=Books&replies_policy=none&exclusive=true")
		#expect(manager.lists.map(\.title) == ["Accessibility", "Books", "Swift"])
	}

	@Test func addsAndRemovesMembers() async throws {
		let status = try JSONSerialization.jsonObject(with: TestFixtures.data("status")) as? [String: Any] ?? [:]
		let account = String(decoding: try JSONSerialization.data(withJSONObject: status["account"] ?? [:]), as: UTF8.self)
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/lists/2/accounts", json: "[]")
		await transport.respond(to: .get, "/api/v1/accounts/search", json: "[\(account)]")
		await transport.respond(to: .post, "/api/v1/lists/2/accounts", json: "{}")
		await transport.respond(to: .delete, "/api/v1/lists/2/accounts", json: "{}")
		let members = ListMembers(list: MastodonList(id: "2", title: "Swift"), client: MastodonClient(instance: server, transport: transport))
		await members.load()
		#expect(members.members.isEmpty)
		await members.search("ali")
		let query = await transport.requests.last?.url.query ?? ""
		#expect(query.contains("following=true"))
		let person = try #require(members.candidates.first)
		#expect(await members.add(person) == "Added to Swift.")
		#expect(await body(transport) == "account_ids%5B%5D=\(person.id)")
		#expect(members.candidates.isEmpty)
		#expect(members.members.map(\.id) == [person.id])
		#expect(await members.remove(person) == "Removed from Swift.")
		#expect(await transport.requests.last?.method == .delete)
		#expect(members.members.isEmpty)
	}

	@Test func togglesMembershipFromAProfile() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/lists", json: listsJSON)
		await transport.respond(to: .get, "/api/v1/accounts/9/lists", json: #"[{"id":"2","title":"Swift"}]"#)
		await transport.respond(to: .delete, "/api/v1/lists/2/accounts", json: "{}")
		await transport.respond(to: .post, "/api/v1/lists/1/accounts", json: #"{"error":"You can only add people you follow"}"#, status: 422)
		let membership = ListMembership(accountID: "9", client: MastodonClient(instance: server, transport: transport))
		await membership.load()
		#expect(membership.memberOf == ["2"])
		#expect(await membership.toggle(MastodonList(id: "2", title: "Swift")) == "Removed from Swift.")
		#expect(membership.memberOf.isEmpty)
		let refused = await membership.toggle(MastodonList(id: "1", title: "Accessibility"))
		#expect(refused.hasPrefix("Couldn't change Accessibility."))
		#expect(refused.contains("You can only add people you follow"))
		#expect(membership.memberOf.isEmpty)
	}
}
