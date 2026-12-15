import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel
@testable import MastodonAPI

@MainActor
@Suite struct NotificationTimelineTests {
	private let server = URL(string: "https://home.example")!

	/// The captured notifications (40, with their Link header).
	private func notificationServer() async throws -> FakeTransport {
		let transport = FakeTransport()
		let link = try TestFixtures.text("live-notifications.link").trimmingCharacters(in: .whitespacesAndNewlines)
		let body = try TestFixtures.data("live-notifications")
		await transport.respond(to: .get, "/api/v1/notifications", with: HTTPResponse(statusCode: 200, headers: ["Link": link, "Content-Type": "application/json"], body: body))
		return transport
	}

	private func client(_ transport: FakeTransport) -> MastodonClient {
		MastodonClient(instance: server, accessToken: "t", transport: transport)
	}

	@Test func loadsTheNewestNotifications() async throws {
		let timeline = NotificationTimeline(source: .notifications(client(try await notificationServer()), syncReadPosition: false))
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .loaded)
		#expect(timeline.items.count == 40)
		#expect(timeline.items.first?.id == "171250")
		#expect(timeline.hasOlder)
		#expect(timeline.emptyMessage.contains("new followers"))
	}

	@Test func opensAtTheNotificationsMarker() async throws {
		let transport = try await notificationServer()
		await transport.respond(to: .get, "/api/v1/markers", json: #"{"notifications":{"last_read_id":"171196","version":1,"updated_at":"2026-12-15T10:00:00.000Z"}}"#)
		let all = try JSONSerialization.jsonObject(with: TestFixtures.data("live-notifications")) as? [Any] ?? []
		await transport.respond(to: .get, "/api/v1/notifications/171196", with: HTTPResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: all[1])))
		let timeline = NotificationTimeline(source: .notifications(client(transport)))
		await timeline.loadIfNeeded()
		#expect(timeline.items.first?.id == "171196")
		#expect(timeline.hasUnreadAbovePending)
		let markerQuery = await transport.requests.first { $0.url.path == "/api/v1/markers" }?.url.query?.removingPercentEncoding
		#expect(markerQuery == "timeline[]=notifications")
	}

	@Test func speaksOfNotifications() async throws {
		let transport = try await notificationServer()
		let timeline = NotificationTimeline(source: .notifications(client(transport), syncReadPosition: false))
		await timeline.loadIfNeeded()
		await transport.respond(to: .get, "/api/v1/notifications", json: "[]")
		await timeline.refresh()
		#expect(timeline.announcement == "No new notifications.")
	}

	@Test func asksForOnlySomeKinds() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/notifications", json: "[]")
		_ = try await client(transport).notifications(limit: 40, maxID: "5", types: [.mention])
		let query = await transport.requests.first?.url.query?.removingPercentEncoding
		#expect(query == "limit=40&max_id=5&types[]=mention")
	}

	@Test func summarisesWhoDidWhat() throws {
		let list = try MastodonJSON.decoder().decode([MastodonNotification].self, from: TestFixtures.data("live-notifications"))
		let environment = TextEnvironment(settings: .default, now: Date())
		let boost = try #require(list.first { $0.type == .reblog })
		let summary = NotificationSummary(notification: boost, in: environment)
		#expect(summary.line.hasSuffix(" boosted your post"))
		#expect(summary.systemImage == "arrow.2.squarepath")
		#expect(summary.post != nil)
	}
}

@Suite struct NotificationPeopleTests {
	@Test func whoDidItComesFirst() throws {
		let list = try MastodonJSON.decoder().decode([MastodonNotification].self, from: TestFixtures.data("live-notifications"))
		let favourite = try #require(list.first { ($0.type == .favourite || $0.type == .reblog) && $0.status != nil })
		let status = try #require(favourite.status)
		let people = PersonChoice.people(in: status, notification: favourite, settings: .default)
		#expect(people.first?.target.id == favourite.account.id)
		#expect(people.first?.label.hasSuffix(PostVariables.action(favourite.type)) == true)
		// Your own post: you're the author after them, once.
		#expect(Set(people.compactMap(\.target.id)).count == people.count)
	}
}

@MainActor
@Suite struct UnreadNotificationsTests {
	@Test func countsFromTheServer() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/notifications/unread_count", json: #"{"count":3}"#)
		let unread = UnreadNotifications(client: MastodonClient(instance: URL(string: "https://home.example")!, accessToken: "t", transport: transport))
		await unread.refresh()
		#expect(unread.count == 3)
	}

	@Test func noBadgeWhereTheServerCantCount() async {
		let unread = UnreadNotifications(fetch: { throw MastodonError.notFound })
		await unread.refresh()
		#expect(unread.count == nil)
	}

	@Test func keepsTheCountWhenOffline() async {
		nonisolated(unsafe) var fail = false
		let unread = UnreadNotifications(fetch: {
			if fail { throw MastodonError.offline }
			return 2
		})
		await unread.refresh()
		fail = true
		await unread.refresh()
		#expect(unread.count == 2)
	}

	@Test func acceptsAndDeclinesFollowRequests() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .post, "/api/v1/follow_requests/7/authorize", json: #"{"id":"7","followed_by":true}"#)
		await transport.respond(to: .post, "/api/v1/follow_requests/8/reject", json: #"{"id":"8","followed_by":false}"#)
		let client = MastodonClient(instance: URL(string: "https://home.example")!, accessToken: "t", transport: transport)
		#expect(try await client.acceptFollowRequest(accountID: "7").followedBy == true)
		#expect(try await client.declineFollowRequest(accountID: "8").followedBy == false)
	}
}
