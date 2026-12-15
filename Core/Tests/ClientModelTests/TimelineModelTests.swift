import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
@Suite struct TimelineModelTests {
	private let server = URL(string: "https://home.example")!

	/// The captured home timeline (40 posts, with its Link header).
	private func homeServer() async throws -> FakeTransport {
		let transport = FakeTransport()
		let link = try TestFixtures.text("live-home.link").trimmingCharacters(in: .whitespacesAndNewlines)
		let body = try TestFixtures.data("live-home")
		await transport.respond(to: .get, "/api/v1/timelines/home", with: HTTPResponse(statusCode: 200, headers: ["Link": link, "Content-Type": "application/json"], body: body))
		return transport
	}

	/// Posts from the capture, as a JSON array, for building other pages.
	private func posts(_ indices: [Int]) throws -> Data {
		let all = try JSONSerialization.jsonObject(with: TestFixtures.data("live-home")) as? [Any] ?? []
		return try JSONSerialization.data(withJSONObject: indices.map { all[$0] })
	}

	private func model(_ transport: FakeTransport) -> TimelineModel {
		TimelineModel(home: MastodonClient(instance: server, accessToken: "t", transport: transport))
	}

	@Test func loadsTheFirstPage() async throws {
		let timeline = model(try await homeServer())
		#expect(timeline.phase == .initial)
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .loaded)
		#expect(timeline.statuses.count == 40)
		#expect(timeline.hasOlder)
	}

	@Test func loadingOlderAppendsWithoutDuplicates() async throws {
		let transport = try await homeServer()
		let timeline = model(transport)
		await timeline.loadIfNeeded()
		let lastID = timeline.statuses.last?.id
		// The next page repeats the last post (servers do that around boosts)
		// and adds one new post (a captured one with a fresh id).
		var page = try JSONSerialization.jsonObject(with: try posts([39, 1])) as? [[String: Any]] ?? []
		page[1]["id"] = "1"
		await transport.respond(to: .get, "/api/v1/timelines/home", with: HTTPResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: page)))

		await timeline.loadOlder()
		#expect(timeline.statuses.count == 41)
		#expect(timeline.statuses[39].id == lastID)
		#expect(timeline.statuses.last?.id == "1")
		#expect(!timeline.hasOlder)
		#expect(timeline.olderProblem == nil)

		await timeline.loadOlder()
		#expect(timeline.statuses.count == 41)
	}

	@Test func anEmptyTimelineIsLoadedNotFailed() async {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/timelines/home", json: "[]")
		let timeline = model(transport)
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .loaded)
		#expect(timeline.statuses.isEmpty)
		#expect(!timeline.hasOlder)
	}

	@Test func aFailedFirstLoadCanBeRetried() async throws {
		let transport = FakeTransport()
		await transport.fail(.get, "/api/v1/timelines/home", with: .offline)
		let timeline = model(transport)
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .failed(MastodonError.offline.message))

		let link = try TestFixtures.text("live-home.link").trimmingCharacters(in: .whitespacesAndNewlines)
		await transport.respond(to: .get, "/api/v1/timelines/home", with: HTTPResponse(statusCode: 200, headers: ["Link": link], body: try TestFixtures.data("live-home")))
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .loaded)
		#expect(timeline.statuses.count == 40)
	}

	@Test func aFailedRefreshKeepsThePosts() async throws {
		let transport = try await homeServer()
		let timeline = model(transport)
		await timeline.loadIfNeeded()
		await transport.fail(.get, "/api/v1/timelines/home", with: .timedOut)
		await timeline.refresh()
		#expect(timeline.statuses.count == 40)
		#expect(timeline.phase == .loaded)
		#expect(timeline.refreshProblem == MastodonError.timedOut.message)
		timeline.clearRefreshProblem()
		#expect(timeline.refreshProblem == nil)
	}

	@Test func aFailedOlderPageIsReportedAtTheEnd() async throws {
		let transport = try await homeServer()
		let timeline = model(transport)
		await timeline.loadIfNeeded()
		await transport.fail(.get, "/api/v1/timelines/home", with: .offline)
		await timeline.loadOlder()
		#expect(timeline.olderProblem == MastodonError.offline.message)
		#expect(timeline.hasOlder)
		#expect(!timeline.isLoadingOlder)
	}

	@Test func anExpiredLoginIsSaidPlainly() async {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/timelines/home", json: #"{"error":"The access token is invalid"}"#, status: 401)
		let timeline = model(transport)
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .failed("Your login is no longer valid. Sign in again."))
	}

	@Test func labelsAreReadAgainstTheTimeOfTheLastLoad() async throws {
		let transport = try await homeServer()
		let statuses = try MastodonJSON.decoder().decode([Status].self, from: TestFixtures.data("live-home"))
		let first = try #require(statuses.first)
		let loadTime = first.displayed.createdAt.addingTimeInterval(5 * 60)
		let timeline = TimelineModel(
			firstPage: { try await MastodonClient(instance: URL(string: "https://home.example")!, transport: transport).homeTimeline() },
			pageAt: { _ in Page(items: []) },
			clock: { loadTime }
		)
		await timeline.loadIfNeeded()
		let label = timeline.label(for: first, templates: .default, settings: .default)
		#expect(label.contains("5 minutes ago"), "\(label)")
	}
}
