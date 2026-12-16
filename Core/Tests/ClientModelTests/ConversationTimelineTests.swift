import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
@Suite struct ConversationTimelineTests {
	private let server = URL(string: "https://example.social")!

	/// One conversation around the fixture post, with its author and, when
	/// asked, someone else.
	private func json(id: String, unread: Bool, withSomeoneElse: Bool) throws -> String {
		let status = try TestFixtures.text("status", extension: "json")
		let statusObject = try JSONSerialization.jsonObject(with: Data(status.utf8)) as? [String: Any] ?? [:]
		var accounts: [Any] = [statusObject["account"] ?? [:]]
		if withSomeoneElse, var other = statusObject["account"] as? [String: Any] {
			other["id"] = "9999"
			other["username"] = "ben"
			other["acct"] = "ben"
			other["display_name"] = "Ben"
			accounts.append(other)
		}
		let object: [String: Any] = ["id": id, "unread": unread, "accounts": accounts, "last_status": statusObject]
		return String(decoding: try JSONSerialization.data(withJSONObject: [object]), as: UTF8.self)
	}

	private func timeline(_ json: String) async throws -> (ConversationTimeline, FakeTransport, MastodonClient) {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/conversations", json: json)
		let client = MastodonClient(instance: server, transport: transport)
		let timeline = ConversationTimeline(source: .directMessages(client))
		await timeline.loadIfNeeded()
		return (timeline, transport, client)
	}

	@Test func readsUnreadFirstAndWhoElseIsIn() async throws {
		let (timeline, _, _) = try await timeline(json(id: "7", unread: true, withSomeoneElse: true))
		let conversation = try #require(timeline.items.first)
		let label = timeline.label(for: conversation, templates: .default, settings: .default)
		#expect(label.hasPrefix("Unread. With "))
		#expect(label.contains(" and Ben."))
		#expect(timeline.notice(for: conversation, settings: .default).hasPrefix("Unread · With "))
	}

	@Test func aConversationWithOnlyTheAuthorDoesNotRepeatThem() async throws {
		let (timeline, _, _) = try await timeline(json(id: "7", unread: false, withSomeoneElse: false))
		let conversation = try #require(timeline.items.first)
		let label = timeline.label(for: conversation, templates: .default, settings: .default)
		#expect(!label.contains("With "))
		#expect(!label.contains("Unread"))
		#expect(timeline.notice(for: conversation, settings: .default).isEmpty)
	}

	@Test func markingReadUpdatesTheListAndTheServer() async throws {
		let (timeline, transport, client) = try await timeline(json(id: "7", unread: true, withSomeoneElse: false))
		let read = try json(id: "7", unread: false, withSomeoneElse: false)
		await transport.respond(to: .post, "/api/v1/conversations/7/read", json: String(read.dropFirst().dropLast()))
		await timeline.markRead(try #require(timeline.items.first), client: client)
		#expect(timeline.items.first?.unread == false)
		#expect(await transport.requests.last?.url.path == "/api/v1/conversations/7/read")
	}

	@Test func aFailedMarkLeavesItUnread() async throws {
		let (timeline, transport, client) = try await timeline(json(id: "7", unread: true, withSomeoneElse: false))
		await transport.respond(to: .post, "/api/v1/conversations/7/read", json: #"{"error":"Nope"}"#, status: 500)
		await timeline.markRead(try #require(timeline.items.first), client: client)
		#expect(timeline.items.first?.unread == true)
	}

	@Test func aConversationWithoutPostsStillDecodes() throws {
		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		let conversation = try decoder.decode(Conversation.self, from: Data(#"{"id":"3","accounts":[],"last_status":null}"#.utf8))
		#expect(conversation.lastStatus == nil)
		#expect(conversation.unread == false)
	}
}
