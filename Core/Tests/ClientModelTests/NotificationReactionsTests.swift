import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
@Suite struct NotificationReactionsTests {
	private let server = URL(string: "https://example.social")!

	/// Serves the fixture's notification `index` as GET /notifications/:id.
	private func transport(serving index: Int) async throws -> (FakeTransport, String) {
		let list = try JSONSerialization.jsonObject(with: TestFixtures.data("notifications")) as? [[String: Any]] ?? []
		let notification = list[index]
		let id = notification["id"] as? String ?? ""
		let json = String(decoding: try JSONSerialization.data(withJSONObject: notification), as: UTF8.self)
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/notifications/\(id)", json: json)
		return (transport, id)
	}

	private func statusJSON() throws -> String {
		try TestFixtures.text("status", extension: "json")
	}

	@Test func readsActionIdentifiers() {
		#expect(NotificationReaction(actionIdentifier: "favourite") == .favourite)
		#expect(NotificationReaction(actionIdentifier: "reply", text: "Thanks!") == .reply("Thanks!"))
		#expect(NotificationReaction(actionIdentifier: "reply", text: "  ") == nil)
		#expect(NotificationReaction(actionIdentifier: "com.apple.UNNotificationDefaultActionIdentifier") == nil)
	}

	@Test func favouritesTheMentioningPost() async throws {
		let (transport, id) = try await transport(serving: 0)
		await transport.respond(to: .post, "/api/v1/statuses/117789500000000000/favourite", json: try statusJSON())
		try await NotificationReactions.perform(.favourite, notificationID: id, client: MastodonClient(instance: server, transport: transport), ownAcct: "me")
		#expect(await transport.requests.last?.url.path == "/api/v1/statuses/117789500000000000/favourite")
	}

	@Test func repliesWithTheMentionsFirst() async throws {
		let (transport, id) = try await transport(serving: 0)
		await transport.respond(to: .post, "/api/v1/statuses", json: try statusJSON())
		try await NotificationReactions.perform(.reply("Thanks!"), notificationID: id, client: MastodonClient(instance: server, transport: transport), ownAcct: "me")
		let request = try #require(await transport.requests.last)
		let body = String(decoding: request.body ?? Data(), as: UTF8.self)
		#expect(body.contains("status=%40bob%40other.example%20Thanks%21"))
		#expect(body.contains("in_reply_to_id=117789500000000000"))
		// A direct message is answered directly.
		#expect(body.contains("visibility=direct"))
	}

	@Test func followsBack() async throws {
		let (transport, id) = try await transport(serving: 1)
		await transport.respond(to: .post, "/api/v1/accounts/3003/follow", json: #"{"id":"3003","following":true}"#)
		try await NotificationReactions.perform(.followBack, notificationID: id, client: MastodonClient(instance: server, transport: transport), ownAcct: "me")
		#expect(await transport.requests.last?.url.path == "/api/v1/accounts/3003/follow")
	}

	@Test func aFailureSaysWhy() async throws {
		let (transport, id) = try await transport(serving: 1)
		await transport.respond(to: .post, "/api/v1/accounts/3003/follow", json: #"{"error":"You have been blocked"}"#, status: 403)
		await #expect(throws: ReactionFailed.self) {
			try await NotificationReactions.perform(.followBack, notificationID: id, client: MastodonClient(instance: server, transport: transport), ownAcct: "me")
		}
		await #expect(throws: ReactionFailed(message: "The post is gone.")) {
			try await NotificationReactions.perform(.boost, notificationID: id, client: MastodonClient(instance: server, transport: transport), ownAcct: "me")
		}
	}
}
