import Foundation
import MastodonAPI
import Synchronization
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
struct SchedulingTests {
	private let server = URL(string: "https://example.social")!
	private let now = Date(timeIntervalSince1970: 1_800_000_000)

	@Test func schedulesInsteadOfPublishing() async {
		let asked = Mutex<Date?>(nil)
		let model = ComposeModel(ownAcct: "me", services: ComposeModel.Services(
			publish: { _, _ in throw MastodonError.notFound },
			limits: { throw MastodonError.notFound },
			schedule: { _, date, _ in
				asked.withLock { $0 = date }
				return date
			}
		))
		model.now = { [now] in now }
		model.text = "Good morning"
		model.scheduledAt = now.addingTimeInterval(120)
		#expect(model.invalidReason == "Schedule it at least 5 minutes from now.")
		#expect(!model.canSend)
		let later = now.addingTimeInterval(3600)
		model.scheduledAt = later
		#expect(model.canSend)
		#expect(await model.send() == nil)
		#expect(model.phase == .scheduled(later))
		#expect(asked.withLock { $0 } == later)
		#expect(model.earliestSchedule == now.addingTimeInterval(360))
	}

	@Test func sendsTheTimeAsISO8601() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .post, "/api/v1/statuses", json: """
		{"id":"5","scheduled_at":"2027-01-15T08:00:00.000Z","params":{"text":"Hi","visibility":"private"},"media_attachments":[]}
		""")
		let client = MastodonClient(instance: server, transport: transport)
		let date = Date(timeIntervalSince1970: 1_799_999_999)
		let scheduled = try await client.schedule(NewPost(text: "Hi"), at: date, idempotencyKey: "k")
		let body = String(decoding: await transport.requests.last?.body ?? Data(), as: UTF8.self)
		#expect(body.contains("scheduled_at=2027-01-15T07%3A59%3A59Z"))
		#expect(scheduled.params.visibility == .private)
		#expect(ScheduledPosts.when(scheduled).hasSuffix(", followers only."))
	}

	@Test func listsReschedulesAndCancels() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/scheduled_statuses", json: """
		[{"id":"2","scheduled_at":"2027-02-01T08:00:00.000Z","params":{"text":"Later"},"media_attachments":[]},
		 {"id":"1","scheduled_at":"2027-01-01T08:00:00.000Z","params":{"text":null},"media_attachments":[]}]
		""")
		await transport.respond(to: .put, "/api/v1/scheduled_statuses/2", json: """
		{"id":"2","scheduled_at":"2026-12-31T08:00:00.000Z","params":{"text":"Later"},"media_attachments":[]}
		""")
		await transport.respond(to: .delete, "/api/v1/scheduled_statuses/1", json: "{}")
		let posts = ScheduledPosts(client: MastodonClient(instance: server, transport: transport))
		await posts.load()
		#expect(posts.posts.map(\.id) == ["1", "2"])
		#expect(ScheduledPosts.title(of: posts.posts[0]) == "Empty post")
		let moved = await posts.reschedule(posts.posts[1], to: Date(timeIntervalSince1970: 1_798_704_000))
		#expect(moved.hasPrefix("Now posts"))
		#expect(posts.posts.map(\.id) == ["2", "1"])
		#expect(await posts.cancel(posts.posts[1]) == "Cancelled.")
		#expect(posts.posts.map(\.id) == ["2"])
	}
}
