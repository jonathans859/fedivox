import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel
@testable import MastodonAPI

/// A home timeline around a saved reading position, with a record of saves.
private final class PositionServer: @unchecked Sendable {
	private let lock = NSLock()
	var marker: Result<String?, MastodonError> = .success(nil)
	var markedPostExists = true
	private(set) var saved: [String] = []
	private(set) var requests: [String] = []
	var failSaves = false

	private func record(_ text: String) {
		lock.withLock { requests.append(text) }
	}

	var source: TimelineSource {
		TimelineSource(
			load: { request in
				switch request {
				case .newest:
					self.record("newest")
					return page([100, 99])
				case .olderThan(let id):
					self.record("older than \(id)")
					return page([9, 8], older: 8)
				case .newerThan(let id):
					self.record("newer than \(id)")
					return id == "10" ? page([12, 11]) : Page(items: [])
				case .page(let cursor):
					let id = cursor.url.query?.split(separator: "=").last.map(String.init) ?? ""
					self.record("newer than \(id)")
					return Page(items: [])
				}
			},
			status: { id in
				self.record("post \(id)")
				guard self.markedPostExists else { throw MastodonError.notFound }
				return posts([Int(id) ?? 0])[0]
			},
			readPosition: { try self.marker.get() },
			saveReadPosition: { id in
				if self.failSaves { throw MastodonError.offline }
				self.lock.withLock { self.saved.append(id) }
			}
		)
	}
}

private func cursor(_ query: String) -> PageCursor<Status> {
	PageCursor(url: URL(string: "https://home.example/api/v1/timelines/home?\(query)")!)
}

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

private func page(_ ids: [Int], older: Int? = nil) -> Page<Status> {
	Page(items: posts(ids), next: older.map { cursor("max_id=\($0)") }, previous: ids.first.map { cursor("min_id=\($0)") })
}

@MainActor
@Suite struct ReadPositionTests {
	private func model(_ server: PositionServer) -> TimelineModel {
		TimelineModel(source: server.source, saveDelay: .milliseconds(20))
	}

	@Test func opensAtTheSavedPositionWithUnreadPostsAbove() async {
		let server = PositionServer()
		server.marker = .success("10")
		let timeline = model(server)
		await timeline.loadIfNeeded()
		// The saved post comes first, so VoiceOver's first focus lands on it.
		#expect(timeline.phase == .loaded)
		#expect(timeline.statuses.map(\.id) == ["10", "9", "8"])
		#expect(timeline.hasUnreadAbovePending)
		#expect(timeline.hasOlder)
		#expect(!server.requests.contains("newer than 10"))

		#expect(await timeline.loadUnreadAbove() == 2)
		#expect(timeline.statuses.map(\.id) == ["12", "11", "10", "9", "8"])
		#expect(timeline.announcement == "2 new posts above.")
		#expect(!timeline.hasUnreadAbovePending)
		#expect(await timeline.loadUnreadAbove() == 0)
	}

	@Test func nothingUnreadAboveSaysNothing() async {
		let server = PositionServer()
		server.marker = .success("12")
		let timeline = model(server)
		await timeline.loadIfNeeded()
		#expect(await timeline.loadUnreadAbove() == 0)
		#expect(timeline.announcement == nil)
		#expect(timeline.statuses.first?.id == "12")
	}

	@Test func withoutASavedPositionItStartsAtTheNewest() async {
		let server = PositionServer()
		let timeline = model(server)
		await timeline.loadIfNeeded()
		#expect(timeline.statuses.map(\.id) == ["100", "99"])
		#expect(!timeline.hasUnreadAbovePending)
	}

	@Test func aDeletedPostStartsAtTheNewest() async {
		let server = PositionServer()
		server.marker = .success("10")
		server.markedPostExists = false
		let timeline = model(server)
		await timeline.loadIfNeeded()
		#expect(timeline.statuses.map(\.id) == ["100", "99"])
		#expect(!timeline.hasUnreadAbovePending)
	}

	@Test func anUnreadableMarkerStartsAtTheNewest() async {
		let server = PositionServer()
		server.marker = .failure(.forbidden(serverMessage: nil))
		let timeline = model(server)
		await timeline.loadIfNeeded()
		#expect(timeline.phase == .loaded)
		#expect(timeline.statuses.map(\.id) == ["100", "99"])
	}

	@Test func thePositionIsSavedOnceItStaysPut() async throws {
		let server = PositionServer()
		let timeline = model(server)
		await timeline.loadIfNeeded()
		timeline.reached("99")
		timeline.reached("100")
		try await Task.sleep(for: .milliseconds(200))
		#expect(server.saved == ["100"])
		timeline.reached("100")
		try await Task.sleep(for: .milliseconds(100))
		#expect(server.saved == ["100"])
	}

	@Test func leavingTheAppSavesAtOnce() async {
		let server = PositionServer()
		let timeline = TimelineModel(source: server.source, saveDelay: .seconds(60))
		await timeline.loadIfNeeded()
		timeline.reached("99")
		await timeline.saveReadPosition()
		#expect(server.saved == ["99"])
	}

	@Test func theRestoredPositionIsNotSavedAgain() async throws {
		let server = PositionServer()
		server.marker = .success("10")
		let timeline = model(server)
		await timeline.loadIfNeeded()
		timeline.reached("10")
		try await Task.sleep(for: .milliseconds(100))
		#expect(server.saved.isEmpty)
	}

	@Test func passingNewerPostsOnTheWayBackToThePositionSavesNothing() async throws {
		let server = PositionServer()
		server.marker = .success("10")
		let timeline = model(server)
		await timeline.loadIfNeeded()
		await timeline.loadUnreadAbove()
		timeline.reached("12")
		timeline.reached("10")
		try await Task.sleep(for: .milliseconds(150))
		#expect(server.saved.isEmpty)
	}

	@Test func aFailedSaveIsRetriedWithTheNextOne() async {
		let server = PositionServer()
		let timeline = TimelineModel(source: server.source, saveDelay: .seconds(60))
		await timeline.loadIfNeeded()
		server.failSaves = true
		timeline.reached("99")
		await timeline.saveReadPosition()
		#expect(server.saved.isEmpty)
		server.failSaves = false
		await timeline.saveReadPosition()
		#expect(server.saved == ["99"])
	}

	@Test func withoutSyncNothingIsReadOrSaved() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/timelines/home", json: "[]")
		let timeline = TimelineModel(home: MastodonClient(instance: URL(string: "https://home.example")!, transport: transport), syncReadPosition: false)
		await timeline.loadIfNeeded()
		timeline.reached("1")
		await timeline.saveReadPosition()
		let paths = await transport.requests.map(\.url.path)
		#expect(!paths.contains("/api/v1/markers"))
	}
}
