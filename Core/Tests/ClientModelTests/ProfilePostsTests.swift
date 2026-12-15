import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel
@testable import MastodonAPI

private let server = URL(string: "https://home.example")!

/// The sample home timeline split into posts with and without media, as JSON.
private func samplePosts() throws -> (withMedia: String, withoutMedia: String) {
	let all = try #require(try JSONSerialization.jsonObject(with: TestFixtures.data("live-home")) as? [[String: Any]])
	func hasMedia(_ post: [String: Any]) -> Bool {
		let shown = post["reblog"] as? [String: Any] ?? post
		return !((shown["media_attachments"] as? [Any]) ?? []).isEmpty
	}
	func json(_ posts: [[String: Any]]) throws -> String {
		String(decoding: try JSONSerialization.data(withJSONObject: posts), as: UTF8.self)
	}
	return (try json(all.filter(hasMedia)), try json(all.filter { !hasMedia($0) }))
}

@Suite struct PostFilterTests {
	@Test func theDefaultIsTheProfilePage() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/accounts/7/statuses", json: "[]")
		let source = TimelineSource.account(MastodonClient(instance: server, transport: transport), id: "7")
		_ = try await source.load(.newest)
		let queries = await transport.requests.map { $0.url.query ?? "" }
		#expect(queries == ["limit=40&exclude_replies=true"])
		#expect(source.words.emptyMessage == "No posts yet.")
	}

	@Test func theServerFiltersRepliesBoostsAndMedia() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/accounts/7/statuses", json: "[]")
		let filter = PostFilter(replies: true, boosts: false, media: .with)
		let source = TimelineSource.account(MastodonClient(instance: server, transport: transport), id: "7", filter: filter)
		_ = try await source.load(.olderThan("100"))
		let queries = await transport.requests.map { $0.url.query ?? "" }
		#expect(queries == ["limit=40&max_id=100&exclude_reblogs=true&only_media=true"])
		#expect(source.words.emptyMessage == "No posts match these filters.")
	}

	@Test func postsWithoutMediaArePickedHereAndReadAhead() async throws {
		let posts = try samplePosts()
		let transport = FakeTransport()
		// The first page has only posts with media; the next has the rest.
		await transport.respond(to: .get, "/api/v1/accounts/7/statuses", json: posts.withMedia, headers: ["Link": "<https://home.example/page2>; rel=\"next\""])
		await transport.respond(to: .get, "/page2", json: posts.withoutMedia)
		let source = TimelineSource.account(MastodonClient(instance: server, transport: transport), id: "7", filter: PostFilter(media: .without))
		let page = try await source.load(.newest)
		#expect(!page.items.isEmpty)
		#expect(page.items.allSatisfy { $0.displayed.mediaAttachments.isEmpty })
		#expect(page.next == nil)
		let paths = await transport.requests.map(\.url.path)
		#expect(paths == ["/api/v1/accounts/7/statuses", "/page2"])
	}

	@Test func readingAheadStops() async throws {
		let posts = try samplePosts()
		let transport = FakeTransport()
		// Every page links to itself and nothing matches.
		await transport.respond(to: .get, "/api/v1/accounts/7/statuses", json: posts.withMedia, headers: ["Link": "<https://home.example/api/v1/accounts/7/statuses?max_id=1>; rel=\"next\""])
		let source = TimelineSource.account(MastodonClient(instance: server, transport: transport), id: "7", filter: PostFilter(media: .without))
		let page = try await source.load(.newest)
		#expect(page.items.isEmpty)
		#expect(page.next != nil)
		#expect(await transport.requests.count == 5)
	}
}

@MainActor
@Suite struct ProfileFilterTests {
	@Test func changingTheFilterReloadsThePosts() async throws {
		let alice = try MastodonJSON.decoder().decode(Account.self, from: TestFixtures.data("live-verify-credentials"))
		let asked = Asked()
		let services = ProfileModel.Services(
			account: { _ in alice },
			resolve: { _ in alice },
			featuredTags: { _ in [] },
			posts: { _, filter in
				asked.add(filter)
				return TimelineSource(load: { _ in Page(items: []) }, status: { _ in throw MastodonError.notFound })
			}
		)
		let model = ProfileModel(target: .local(alice), services: services)
		await model.load()
		let first = model.posts
		await model.setFilter(PostFilter(boosts: false))
		#expect(model.filter == PostFilter(boosts: false))
		#expect(model.posts !== first)
		#expect(model.posts?.phase == .loaded)
		// The same filter again doesn't reload.
		await model.setFilter(PostFilter(boosts: false))
		#expect(asked.filters == [PostFilter(), PostFilter(boosts: false)])
	}

	@Test func emptyFollowListsSayWhy() {
		#expect(AccountListModel.emptyMessage(.followers, count: 0) == "No one follows this account yet.")
		#expect(AccountListModel.emptyMessage(.following, count: 0) == "This account doesn't follow anyone yet.")
		#expect(AccountListModel.emptyMessage(.following, count: 12) == "This list is hidden, or your server can't see it.")
	}
}

private final class Asked: @unchecked Sendable {
	private let lock = NSLock()
	private(set) var filters: [PostFilter] = []
	func add(_ filter: PostFilter) { lock.withLock { filters.append(filter) } }
}
