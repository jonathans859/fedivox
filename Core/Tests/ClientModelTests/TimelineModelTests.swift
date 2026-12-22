import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel
@testable import MastodonAPI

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
		TimelineModel(home: MastodonClient(instance: server, accessToken: "t", transport: transport), syncReadPosition: false)
	}

	@Test func loadsTheFirstPage() async throws {
		let timeline = model(try await homeServer())
		#expect(timeline.phase == .initial)
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .loaded)
		#expect(timeline.statuses.count == 40)
		#expect(timeline.hasOlder)
	}

	@Test func rememberedTextsAreWhatAFreshRenderGives() async throws {
		let timeline = model(try await homeServer())
		await timeline.loadIfNeeded()
		let environment = TextEnvironment(now: timeline.now)
		// Twice: the second round comes from memory.
		for _ in 0..<2 {
			for status in timeline.statuses {
				#expect(timeline.label(for: status, templates: .default, settings: .default) == PostTemplates.default.label(for: status, in: environment))
				#expect(timeline.summary(for: status, settings: .default) == PostSummary(status: status, in: environment))
			}
		}
	}

	@Test func anEditedPostIsRenderedAgain() async throws {
		let timeline = model(try await homeServer())
		await timeline.loadIfNeeded()
		let post = try #require(timeline.statuses.first { $0.reblog == nil && $0.spoilerText.isEmpty })
		let before = timeline.label(for: post, templates: .default, settings: .default)
		var edited = post
		edited.content = "<p>Edited words.</p>"
		timeline.replace(edited)
		let shown = try #require(timeline.statuses.first { $0.id == post.id })
		let after = timeline.label(for: shown, templates: .default, settings: .default)
		#expect(after != before)
		#expect(after.contains("Edited words."))
		#expect(timeline.summary(for: shown, settings: .default).text == "Edited words.")
	}

	@Test func textsFollowTheTemplatesAndSettings() async throws {
		let timeline = model(try await homeServer())
		await timeline.loadIfNeeded()
		let post = try #require(timeline.statuses.first { $0.reblog == nil })
		let standard = timeline.label(for: post, templates: .default, settings: .default)
		let own = PostTemplates([.post: .written("{{ author }} wrote something")])
		#expect(timeline.label(for: post, templates: own, settings: .default).hasSuffix(" wrote something"))
		#expect(timeline.label(for: post, templates: .default, settings: .default) == standard)
		let absolute = TextSettings(timeFormat: .absolute)
		#expect(timeline.label(for: post, templates: .default, settings: absolute) == PostTemplates.default.label(for: post, in: TextEnvironment(settings: absolute, now: timeline.now)))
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
		let added = await timeline.refresh()
		#expect(added == 0)
		#expect(timeline.statuses.count == 40)
		#expect(timeline.phase == .loaded)
		#expect(timeline.announcement == MastodonError.timedOut.message)
		timeline.clearAnnouncement()
		#expect(timeline.announcement == nil)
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
		let client = MastodonClient(instance: URL(string: "https://home.example")!, transport: transport)
		let timeline = TimelineModel(source: .home(client, syncReadPosition: false), clock: { loadTime })
		await timeline.loadIfNeeded()
		let label = timeline.label(for: first, templates: .default, settings: .default)
		#expect(label.contains("5 minutes ago"), "\(label)")
	}

}

/// Pages answered by cursor, for the refresh logic.
private final class ScriptedPages: @unchecked Sendable {
	private let lock = NSLock()
	private var firstPages: [Page<Status>]
	private let newer: (_ minID: Int) -> Page<Status>
	private(set) var requested: [String] = []

	init(first: [Page<Status>], newer: @escaping (_ minID: Int) -> Page<Status>) {
		self.firstPages = first
		self.newer = newer
	}

	func first() -> Page<Status> {
		lock.withLock {
			requested.append("first")
			return firstPages.count > 1 ? firstPages.removeFirst() : firstPages[0]
		}
	}

	func page(_ cursor: PageCursor<Status>) -> Page<Status> {
		let query = cursor.url.query ?? ""
		lock.withLock { requested.append(query) }
		let minID = query.split(separator: "=").last.flatMap { Int($0) } ?? 0
		return newer(minID)
	}

	func load(_ request: TimelineRequest) -> Page<Status> {
		switch request {
		case .newest: first()
		case .page(let cursor): page(cursor)
		case .newerThan(let id): page(PageCursor(url: URL(string: "https://home.example/api/v1/timelines/home?min_id=\(id)")!))
		case .olderThan(let id):
			lock.withLock {
				requested.append("max_id=\(id)")
				return Page(items: [])
			}
		}
	}

	var source: TimelineSource {
		TimelineSource(load: { self.load($0) }, status: { id in
			guard let post = posts([Int(id) ?? 0]).first else { throw MastodonError.notFound }
			return post
		})
	}
}

private func cursor(_ query: String) -> PageCursor<Status> {
	PageCursor(url: URL(string: "https://home.example/api/v1/timelines/home?\(query)")!)
}

/// Captured posts given the ids asked for, newest first.
private func posts(_ ids: [Int]) -> [Status] {
	guard let data = try? TestFixtures.data("live-home"),
		let all = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
	else { return [] }
	let objects = ids.enumerated().map { index, id -> [String: Any] in
		var object = all[index % all.count]
		object["id"] = String(id)
		return object
	}
	guard let json = try? JSONSerialization.data(withJSONObject: objects) else { return [] }
	return (try? MastodonJSON.decoder().decode([Status].self, from: json)) ?? []
}

/// A page of the given ids whose `previous` cursor asks for posts newer than
/// the first id, like the server's Link header.
private func page(_ ids: [Int], older: Int? = nil) -> Page<Status> {
	Page(
		items: posts(ids),
		next: older.map { cursor("max_id=\($0)") },
		previous: ids.first.map { cursor("min_id=\($0)") }
	)
}

@MainActor
@Suite struct TimelineRefreshTests {
	private func timeline(_ pages: ScriptedPages, clock: @escaping @Sendable () -> Date = { Date() }) -> TimelineModel {
		TimelineModel(source: pages.source, clock: clock)
	}

	@Test func newerPostsAreAddedAboveWithoutReplacingAnything() async {
		let pages = ScriptedPages(first: [page([10, 9, 8], older: 8)]) { minID in
			minID == 10 ? page([13, 12, 11]) : Page(items: [])
		}
		let model = timeline(pages)
		await model.loadIfNeeded()
		let added = await model.refresh()
		#expect(added == 3)
		#expect(model.statuses.map(\.id) == ["13", "12", "11", "10", "9", "8"])
		#expect(model.announcement == "3 new posts above.")
		#expect(model.hasOlder)
		#expect(pages.requested == ["first", "min_id=10", "min_id=13"])
	}

	@Test func manyNewPostsArriveOverSeveralPages() async {
		let pages = ScriptedPages(first: [page([10, 9])]) { minID in
			switch minID {
			case 10: page([12, 11])
			case 12: page([14, 13])
			default: Page(items: [])
			}
		}
		let model = timeline(pages)
		await model.loadIfNeeded()
		await model.refresh()
		#expect(model.statuses.map(\.id) == ["14", "13", "12", "11", "10", "9"])
		#expect(model.announcement == "4 new posts above.")
	}

	@Test func nothingNewIsSaid() async {
		let pages = ScriptedPages(first: [page([10, 9])]) { _ in Page(items: []) }
		let model = timeline(pages)
		await model.loadIfNeeded()
		#expect(await model.refresh() == 0)
		#expect(model.statuses.map(\.id) == ["10", "9"])
		#expect(model.announcement == "No new posts.")
	}

	@Test func aQuietRefreshOnlySpeaksAboutNewPosts() async {
		var newest = 10
		let pages = ScriptedPages(first: [page([10, 9])]) { minID in
			minID < newest ? page([newest]) : Page(items: [])
		}
		let model = timeline(pages)
		await model.loadIfNeeded()
		await model.refresh(quiet: true)
		#expect(model.announcement == nil)
		newest = 11
		await model.refresh(quiet: true)
		#expect(model.announcement == "1 new post above.")
	}

	@Test func aQuietRefreshThatFailsSaysNothing() async throws {
		let transport = FakeTransport()
		let link = try TestFixtures.text("live-home.link").trimmingCharacters(in: .whitespacesAndNewlines)
		await transport.respond(to: .get, "/api/v1/timelines/home", with: HTTPResponse(statusCode: 200, headers: ["Link": link], body: try TestFixtures.data("live-home")))
		let model = TimelineModel(home: MastodonClient(instance: URL(string: "https://home.example")!, transport: transport), syncReadPosition: false)
		await model.loadIfNeeded()
		await transport.fail(.get, "/api/v1/timelines/home", with: .offline)
		await model.refresh(quiet: true)
		#expect(model.announcement == nil)
		#expect(model.statuses.count == 40)
	}

	@Test func oneNewPostIsSingular() async {
		let pages = ScriptedPages(first: [page([10])]) { minID in minID == 10 ? page([11]) : Page(items: []) }
		let model = timeline(pages)
		await model.loadIfNeeded()
		await model.refresh()
		#expect(model.announcement == "1 new post above.")
	}

	@Test func fallingTooFarBehindStartsFromTheNewestPage() async {
		// Every newer page is full, so the gap never closes.
		let pages = ScriptedPages(first: [page([10, 9]), page([1_000, 999])]) { minID in
			page([minID + 2, minID + 1])
		}
		let model = timeline(pages)
		await model.loadIfNeeded()
		await model.refresh()
		#expect(model.statuses.map(\.id) == ["1000", "999"])
		#expect(pages.requested.count == 2 + TimelineModel.maxNewerPages)
	}

	@Test func aQuietRefreshFarBehindKeepsWhatIsBeingRead() async {
		let pages = ScriptedPages(first: [page([10, 9]), page([1_000, 999])]) { minID in
			page([minID + 2, minID + 1])
		}
		let model = timeline(pages)
		await model.loadIfNeeded()
		let added = await model.refresh(quiet: true)
		#expect(added == 2 * TimelineModel.maxNewerPages)
		#expect(model.statuses.map(\.id) == (9...(10 + added)).reversed().map(String.init))
		// The next one goes on from there.
		await model.refresh(quiet: true)
		#expect(model.statuses.count == 2 + 2 * added)
		#expect(model.statuses.suffix(2).map(\.id) == ["10", "9"])
	}

	@Test func severalPagesMoveTheListOnce() async {
		let seen = SeenCounts()
		let pages = ScriptedPages(first: [page([10, 9])]) { minID in
			switch minID {
			case 10: page([12, 11])
			case 12: page([14, 13])
			default: Page(items: [])
			}
		}
		let scripted = pages.source
		var source = scripted
		let box = ModelBox()
		source.load = { request in
			await seen.add(box.model?.statuses.count ?? 0)
			return try await scripted.load(request)
		}
		let model = TimelineModel(source: source)
		box.model = model
		await model.loadIfNeeded()
		await model.refresh()
		#expect(model.statuses.count == 6)
		#expect(model.insertions == 1)
		// Nothing went in while more pages were still loading.
		#expect(seen.counts == [0, 2, 2, 2])
	}

	@Test func pagesBeforeAFailureStayAndTheNextRefreshGoesOn() async {
		let failing = OffsetClock()
		failing.seconds = 1
		let pages = ScriptedPages(first: [page([10, 9])]) { minID in
			switch minID {
			case 10: page([12, 11])
			case 12: page([14, 13])
			default: Page(items: [])
			}
		}
		let scripted = pages.source
		var source = scripted
		source.load = { request in
			if failing.seconds == 1, case .page(let cursor) = request, cursor.url.query == "min_id=12" {
				throw MastodonError.offline
			}
			return try await scripted.load(request)
		}
		let model = TimelineModel(source: source)
		await model.loadIfNeeded()
		#expect(await model.refresh() == 2)
		#expect(model.statuses.map(\.id) == ["12", "11", "10", "9"])
		failing.seconds = 0
		#expect(await model.refresh() == 2)
		#expect(model.statuses.map(\.id) == ["14", "13", "12", "11", "10", "9"])
	}

	@Test func oneSwipeAwayIsBeside() async {
		let pages = ScriptedPages(first: [page([10, 9, 8])]) { _ in Page(items: []) }
		let model = timeline(pages)
		await model.loadIfNeeded()
		#expect(model.isBeside("10", "10"))
		#expect(model.isBeside("10", "9"))
		#expect(model.isBeside("9", "10"))
		#expect(!model.isBeside("10", "8"))
		#expect(!model.isBeside("10", "gone"))
	}

	@Test func refreshingBeforeTheFirstLoadJustLoads() async {
		let pages = ScriptedPages(first: [page([10, 9])]) { _ in Page(items: []) }
		let model = timeline(pages)
		await model.refresh()
		#expect(model.phase == .loaded)
		#expect(model.statuses.count == 2)
		#expect(model.announcement == nil)
	}

	@Test func stalenessFollowsTheLastUpdate() async {
		let start = Date(timeIntervalSince1970: 1_000_000)
		let offset = OffsetClock()
		let pages = ScriptedPages(first: [page([10])]) { _ in Page(items: []) }
		let model = timeline(pages) { start.addingTimeInterval(offset.seconds) }
		#expect(!model.isStale(after: 300))
		await model.loadIfNeeded()
		offset.seconds = 299
		#expect(!model.isStale(after: 300))
		offset.seconds = 301
		#expect(model.isStale(after: 300))
		await model.refresh()
		#expect(!model.isStale(after: 300))
	}
}

/// The model under test, for a source that looks at it while loading.
@MainActor
private final class ModelBox {
	var model: TimelineModel?
}

/// How many posts were listed at each request.
@MainActor
private final class SeenCounts {
	private(set) var counts: [Int] = []
	func add(_ count: Int) { counts.append(count) }
}

private final class OffsetClock: @unchecked Sendable {
	private let lock = NSLock()
	private var value: TimeInterval = 0
	var seconds: TimeInterval {
		get { lock.withLock { value } }
		set { lock.withLock { value = newValue } }
	}
}
