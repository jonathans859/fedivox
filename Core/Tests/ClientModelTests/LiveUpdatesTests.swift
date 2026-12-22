import Foundation
import MastodonAPI
import Synchronization
import TestFixtures
import Testing
@testable import ClientModel

/// Waits for something that happens in another task.
@MainActor
private func eventually(_ condition: @MainActor () async -> Bool) async -> Bool {
	for _ in 0..<300 {
		if await condition() { return true }
		try? await Task.sleep(for: .milliseconds(10))
	}
	return false
}

/// Captured posts with the given ids, newest first.
private func posts(_ ids: [Int]) -> [Status] {
	guard let data = try? TestFixtures.data("live-home"),
		let all = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
	else { return [] }
	let objects = ids.enumerated().map { index, id -> [String: Any] in
		var object = all[index % all.count]
		object["id"] = String(id)
		object["reblog"] = NSNull()
		return object
	}
	guard let json = try? JSONSerialization.data(withJSONObject: objects) else { return [] }
	return (try? MastodonJSON.decoder().decode([Status].self, from: json)) ?? []
}

private func frame(_ event: String, stream: [String], payload: String) -> String {
	let data = (try? JSONSerialization.data(withJSONObject: ["stream": stream, "event": event, "payload": payload])) ?? Data()
	return String(decoding: data, as: UTF8.self)
}

private func updateFrame(_ id: Int, stream: [String] = ["user"]) -> String {
	let data = (try? MastodonJSON.encoder().encode(posts([id])[0])) ?? Data()
	return frame("update", stream: stream, payload: String(decoding: data, as: UTF8.self))
}

/// Hands out a new fake socket for each connection.
private final class Sockets: Sendable {
	private let opened = Mutex<[FakeWebSocket]>([])

	func open() -> FakeWebSocket {
		let socket = FakeWebSocket()
		opened.withLock { $0.append(socket) }
		return socket
	}

	var all: [FakeWebSocket] { opened.withLock { $0 } }
}

@MainActor
@Suite struct LiveUpdatesTests {
	private func live(_ sockets: Sockets) -> LiveUpdates {
		LiveUpdates(retryDelays: [.milliseconds(10)]) { sockets.open() }
	}

	@Test func subscribesAndRoutesByStream() async throws {
		let sockets = Sockets()
		let live = live(sockets)
		let home = live.signals(for: .user)
		let local = live.signals(for: .local)
		live.start()
		#expect(await eventually { live.state == .live })
		let socket = try #require(sockets.all.first)
		let sent = await socket.sent
		#expect(sent.contains(StreamName.user.message("subscribe")))
		#expect(sent.contains(StreamName.local.message("subscribe")))

		await socket.push(updateFrame(7))
		var iterator = home.makeAsyncIterator()
		guard case .event(.update(let status)) = await iterator.next() else {
			Issue.record("No update on the home stream")
			return
		}
		#expect(status.id == "7")
		// The local stream heard nothing of it: next is its own post.
		await socket.push(updateFrame(8, stream: ["public:local"]))
		var localIterator = local.makeAsyncIterator()
		guard case .event(.update(let localStatus)) = await localIterator.next() else {
			Issue.record("No update on the local stream")
			return
		}
		#expect(localStatus.id == "8")
		live.stop()
	}

	@Test func reconnectsAndSaysWhatMayBeMissing() async throws {
		let sockets = Sockets()
		let live = live(sockets)
		let home = live.signals(for: .user)
		live.start()
		#expect(await eventually { live.state == .live })
		await sockets.all[0].drop()
		#expect(await eventually { sockets.all.count == 2 && live.state == .live })
		#expect(await sockets.all[1].sent.contains(StreamName.user.message("subscribe")))
		var iterator = home.makeAsyncIterator()
		guard case .missedEvents = await iterator.next() else {
			Issue.record("No catch-up after reconnecting")
			return
		}
		live.stop()
		#expect(live.state == .off)
	}

	@Test func unsubscribesWhenNobodyListens() async throws {
		let sockets = Sockets()
		let live = live(sockets)
		live.start()
		#expect(await eventually { live.state == .live })
		let listening = Task { @MainActor in
			for await _ in live.signals(for: .hashtag("swift")) {}
		}
		let socket = sockets.all[0]
		#expect(await eventually { await socket.sent.contains(StreamName.hashtag("swift").message("subscribe")) })
		listening.cancel()
		#expect(await eventually { await socket.sent.contains(StreamName.hashtag("swift").message("unsubscribe")) })
		live.stop()
	}
}

/// A home timeline whose server has posts 1 to 3, and more when the test
/// adds them.
private final class Server: Sendable {
	private let newest = Mutex<[Int]>([3, 2, 1])

	func add(_ ids: [Int]) {
		newest.withLock { $0 = ids + $0 }
	}

	var source: TimelineSource {
		TimelineSource(
			load: { request in
				let all = self.newest.withLock { $0 }
				switch request {
				case .newest: return Page(items: posts(all))
				case .newerThan(let id):
					let top = Int(id) ?? 0
					return Page(items: posts(all.filter { $0 > top }))
				case .olderThan, .page: return Page(items: [])
				}
			},
			status: { id in
				guard let post = posts([Int(id) ?? 0]).first else { throw MastodonError.notFound }
				return post
			},
			live: .posts(on: .user)
		)
	}
}

@MainActor
@Suite struct LiveTimelineTests {
	private func timeline(_ server: Server) async -> TimelineModel {
		let timeline = TimelineModel(source: server.source, liveDelay: .milliseconds(20))
		await timeline.loadIfNeeded()
		return timeline
	}

	@Test func newPostsGoOnTopTogether() async throws {
		let timeline = await timeline(Server())
		timeline.apply(.insert(posts([4])[0]))
		timeline.apply(.insert(posts([5])[0]))
		timeline.apply(.insert(posts([5])[0]))
		#expect(timeline.items.map(\.id) == ["3", "2", "1"])
		#expect(await eventually { timeline.liveInsertions == 1 })
		#expect(timeline.insertions == 1)
		#expect(timeline.items.map(\.id) == ["5", "4", "3", "2", "1"])
	}

	@Test func editsAndDeletionsApplyButTheReadPostStays() async throws {
		let timeline = await timeline(Server())
		var edited = posts([2])[0]
		edited.spoilerText = "Edited"
		timeline.apply(.replace(edited))
		#expect(timeline.items[1].spoilerText == "Edited")
		timeline.reached("3")
		timeline.apply(.removePost("3"))
		timeline.apply(.removePost("1"))
		#expect(timeline.items.map(\.id) == ["3", "2"])
	}

	@Test func aGapWaitsForTheRefresh() async throws {
		let server = Server()
		let timeline = await timeline(server)
		// Missed while away: the timeline isn't caught up until it refreshes.
		server.add([5, 4])
		let caughtUp = Task { await timeline.catchUp() }
		await caughtUp.value
		#expect(timeline.items.map(\.id) == ["5", "4", "3", "2", "1"])
		#expect(timeline.liveInsertions == 1)
		#expect(timeline.insertions == 1)
		// Caught up again: live posts go in.
		timeline.apply(.insert(posts([6])[0]))
		#expect(await eventually { timeline.items.first?.id == "6" })
	}

	@Test func followsItsStream() async throws {
		let sockets = Sockets()
		let live = LiveUpdates(retryDelays: [.milliseconds(10)]) { sockets.open() }
		let timeline = await timeline(Server())
		let following = Task { await timeline.follow(live) }
		live.start()
		#expect(await eventually { live.state == .live })
		await sockets.all[0].push(updateFrame(9))
		#expect(await eventually { timeline.items.first?.id == "9" })
		following.cancel()
		live.stop()
	}
}
