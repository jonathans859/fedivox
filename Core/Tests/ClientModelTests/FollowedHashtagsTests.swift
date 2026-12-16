import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
struct FollowedHashtagsTests {
	private let server = URL(string: "https://example.social")!

	@Test func followsAndUnfollows() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/followed_tags", json: #"[{"name":"swift","url":"https://example.social/tags/swift"}]"#)
		await transport.respond(to: .post, "/api/v1/tags/Accessibility/follow", json: #"{"name":"Accessibility","url":null,"following":true}"#)
		await transport.respond(to: .post, "/api/v1/tags/swift/unfollow", json: #"{"name":"swift","url":null,"following":false}"#)
		let model = FollowedHashtags(client: MastodonClient(instance: server, transport: transport))
		await model.load()
		#expect(await model.follow(" #Swift ") == "You already follow #swift.")
		#expect(await model.follow("two words").hasPrefix("Couldn't follow it."))
		#expect(await model.follow("#Accessibility") == "Following #Accessibility.")
		#expect(model.tags.map(\.name) == ["Accessibility", "swift"])
		#expect(await model.unfollow(Tag(name: "swift", url: nil)) == "Unfollowed #swift.")
		#expect(model.tags.map(\.name) == ["Accessibility"])
	}

	@Test func listsMutedPeopleAndDropsUnmuted() async throws {
		let status = try JSONSerialization.jsonObject(with: TestFixtures.data("status")) as? [String: Any] ?? [:]
		let account = String(decoding: try JSONSerialization.data(withJSONObject: status["account"] ?? [:]), as: UTF8.self)
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/mutes", json: "[\(account)]")
		let model = AccountListModel.hidden(.unmute, client: MastodonClient(instance: server, transport: transport))
		await model.loadIfNeeded()
		let person = try #require(model.accounts.first)
		model.remove(person)
		#expect(model.accounts.isEmpty)
		#expect(model.emptyMessage == "You haven't muted anyone.")
	}

	@Test func listsFollowRequests() async throws {
		let status = try JSONSerialization.jsonObject(with: TestFixtures.data("status")) as? [String: Any] ?? [:]
		let account = String(decoding: try JSONSerialization.data(withJSONObject: status["account"] ?? [:]), as: UTF8.self)
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/follow_requests", json: "[\(account)]")
		let model = AccountListModel.followRequests(client: MastodonClient(instance: server, transport: transport))
		await model.loadIfNeeded()
		#expect(model.accounts.count == 1)
		#expect(await transport.requests.last?.url.query == "limit=80")
	}
}
