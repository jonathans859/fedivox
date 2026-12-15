import Foundation
import Testing
@testable import MastodonAPI

/// Responses captured from a real glitch-soc 5.0 server (2026-12-15) and
/// anonymized: people, text, servers, hashtags and link paths are replaced,
/// while the structure, ids, dates and enum values are as the server sent them.
/// They prove the models read real-world data, not just handwritten examples.
@Suite struct LiveFixtureTests {
	private let instance = URL(string: "https://home.example")!

	private func text(_ name: String, _ ext: String) throws -> String {
		guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
			throw Fixture.Missing(name: name)
		}
		return try String(contentsOf: url, encoding: .utf8)
	}

	private func client(serving path: String, fixture: String, link: String? = nil) async throws -> (MastodonClient, FakeTransport) {
		let fake = FakeTransport()
		var headers = HTTPHeaders()
		if let link {
			headers["Link"] = try text(link, "txt").trimmingCharacters(in: .whitespacesAndNewlines)
		}
		await fake.respond(to: .get, path, json: try text(fixture, "json"), headers: headers)
		return (MastodonClient(instance: instance, accessToken: "token", transport: fake), fake)
	}

	@Test func everyPostOfARealHomeTimelineIsReadable() async throws {
		let (client, _) = try await client(serving: "/api/v1/timelines/home", fixture: "live-home", link: "live-home.link")

		let page = try await client.homeTimeline(limit: 40)

		#expect(page.items.count == 40)
		#expect(page.unreadableCount == 0)
		#expect(page.items.contains { $0.reblog != nil })
		#expect(page.items.contains { !$0.displayed.mediaAttachments.isEmpty })
		#expect(page.items.contains { $0.displayed.card != nil })
		// The paging links point back at the same server, so both cursors exist.
		#expect(page.next?.url.query?.contains("max_id=") == true)
		#expect(page.previous?.url.query?.contains("min_id=") == true)
	}

	@Test func everyRealNotificationIsReadable() throws {
		let list = try MastodonJSON.decoder().decode(LossyArray<MastodonNotification>.self, from: Fixture.data("live-notifications"))
		#expect(list.elements.count == 40)
		#expect(list.failures == 0)
		let kinds = Set(list.elements.map(\.type))
		for kind in [MastodonNotification.Kind.mention, .favourite, .follow, .reblog, .poll, .update] {
			#expect(kinds.contains(kind), "\(kind.rawValue)")
		}
		#expect(list.elements.filter { $0.type == .follow }.allSatisfy { $0.status == nil })
		#expect(list.elements.filter { $0.type == .mention }.allSatisfy { $0.status != nil })
	}

	@Test func aRealThreadIsReadable() async throws {
		let status = try Fixture.decode(Status.self, from: "live-status")
		let context = try Fixture.decode(StatusContext.self, from: "live-context")
		#expect(!context.ancestors.isEmpty || !context.descendants.isEmpty)
		#expect(context.ancestors.allSatisfy { $0.id != status.id })
		#expect(context.descendants.allSatisfy { $0.id != status.id })
	}

	@Test func theSignedInAccountIsReadable() throws {
		let me = try Fixture.decode(Account.self, from: "live-verify-credentials")
		#expect(me.acct == "user1")
		#expect(!me.fields.isEmpty)
		// verified_at comes with a +00:00 offset here, unlike other dates.
		#expect(me.fields.contains { $0.verifiedAt != nil })
	}

	@Test func aGlitchServerIsReadable() throws {
		let server = try Fixture.decode(Instance.self, from: "live-instance")
		#expect(server.version.contains("glitch"))
		#expect(server.apiVersions?.mastodon == 12)
		#expect(server.configuration?.statuses?.maxCharacters != nil)
	}
}
