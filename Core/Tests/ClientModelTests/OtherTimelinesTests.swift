import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel
@testable import MastodonAPI

@MainActor
@Suite struct OtherTimelinesTests {
	private let server = URL(string: "https://home.example")!

	private func client(_ transport: FakeTransport) -> MastodonClient {
		MastodonClient(instance: server, accessToken: "t", transport: transport)
	}

	@Test func asksForTheRightTimeline() async throws {
		let transport = FakeTransport()
		for path in ["/api/v1/timelines/public", "/api/v1/timelines/tag/swift", "/api/v1/timelines/list/42", "/api/v1/bookmarks", "/api/v1/favourites"] {
			await transport.respond(to: .get, path, json: "[]")
		}
		let client = client(transport)
		_ = try await client.statuses(from: .local, limit: 40)
		_ = try await client.statuses(from: .federated, limit: 40, maxID: "9")
		_ = try await client.statuses(from: .hashtag("swift"))
		_ = try await client.statuses(from: .list("42"))
		_ = try await client.statuses(from: .bookmarks)
		_ = try await client.statuses(from: .favourites)
		let urls = await transport.requests.map { "\($0.url.path)?\($0.url.query ?? "")" }
		#expect(urls == [
			"/api/v1/timelines/public?limit=40&local=true",
			"/api/v1/timelines/public?limit=40&max_id=9",
			"/api/v1/timelines/tag/swift?",
			"/api/v1/timelines/list/42?",
			"/api/v1/bookmarks?",
			"/api/v1/favourites?",
		])
	}

	@Test func bookmarksNeverPageByPostID() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/bookmarks", with: HTTPResponse(statusCode: 200, body: try TestFixtures.data("live-home")))
		let timeline = TimelineModel(source: .statuses(.bookmarks, client: client(transport)))
		await timeline.loadIfNeeded()
		#expect(timeline.items.count == 40)
		await timeline.refresh()
		let queries = await transport.requests.map { $0.url.query ?? "" }
		#expect(queries.allSatisfy { !$0.contains("min_id") && !$0.contains("max_id") })
		#expect(timeline.announcement == "No new posts.")
		#expect(timeline.emptyMessage == "Posts you bookmark show up here.")
	}

	@Test func mentionsAskForMentionsOnly() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/notifications", json: "[]")
		let timeline = NotificationTimeline(source: .mentions(client(transport)))
		await timeline.loadIfNeeded()
		let query = await transport.requests.first?.url.query?.removingPercentEncoding
		#expect(query == "limit=40&types[]=mention")
		#expect(await transport.requests.allSatisfy { $0.url.path != "/api/v1/markers" })
	}

	@Test func listsAndHashtagsLoadSorted() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/lists", json: #"[{"id":"2","title":"work"},{"id":"1","title":"Friends"}]"#)
		await transport.respond(to: .get, "/api/v1/followed_tags", json: #"[{"name":"swift","url":"https://home.example/tags/swift"},{"name":"Accessibility","url":""}]"#)
		let directory = TimelineDirectory(client: client(transport))
		await directory.load()
		#expect(directory.lists.map(\.title) == ["Friends", "work"])
		#expect(directory.hashtags.map(\.name) == ["Accessibility", "swift"])
		#expect(directory.problem == nil)
	}

	@Test func oneFailureDoesntHideTheOther() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/lists", json: #"[{"id":"1","title":"Friends"}]"#)
		await transport.respond(to: .get, "/api/v1/followed_tags", json: #"{"error":"Gone"}"#, status: 500)
		let directory = TimelineDirectory(client: client(transport))
		await directory.load()
		#expect(directory.lists.count == 1)
		#expect(directory.problem != nil)
	}
}
