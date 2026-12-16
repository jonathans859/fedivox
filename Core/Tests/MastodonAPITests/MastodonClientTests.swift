import Foundation
import TestFixtures
import Testing
@testable import MastodonAPI

private let instance = URL(string: "https://example.social")!

private func makeClient(token: String? = "secret-token") -> (MastodonClient, FakeTransport) {
	let fake = FakeTransport()
	let client = MastodonClient(instance: instance, accessToken: token, userAgent: "TestAgent/1.0", transport: fake)
	return (client, fake)
}

/// A timeline array: the full post, the boost, and one element no server should send.
private func timelineJSON() throws -> String {
	let full = String(decoding: try Fixture.data("status"), as: UTF8.self)
	let boost = String(decoding: try Fixture.data("status-boost-of-quote"), as: UTF8.self)
	return "[\(full), \(boost), {\"id\": \"broken\"}]"
}

@Suite struct MastodonClientRequestTests {
	@Test func sendsTokenAcceptAndUserAgent() async throws {
		let (client, fake) = makeClient()
		let account = String(decoding: try Fixture.data("status"), as: UTF8.self)
		let accountOnly = try MastodonJSON.encoder().encode(MastodonJSON.decoder().decode(Status.self, from: Data(account.utf8)).account)
		await fake.respond(to: .get, "/api/v1/accounts/verify_credentials", json: String(decoding: accountOnly, as: UTF8.self))

		let me = try await client.verifyCredentials()

		#expect(me.acct == "alice")
		let request = try #require(await fake.requests.first)
		#expect(request.headers["Authorization"] == "Bearer secret-token")
		#expect(request.headers["Accept"] == "application/json")
		#expect(request.headers["User-Agent"] == "TestAgent/1.0")
		#expect(request.url.absoluteString == "https://example.social/api/v1/accounts/verify_credentials")
	}

	@Test func sendsNoAuthorizationWithoutAToken() async throws {
		let (client, fake) = makeClient(token: nil)
		await fake.respond(to: .get, "/api/v2/instance", json: String(decoding: try Fixture.data("instance"), as: UTF8.self))

		let info = try await client.instanceInfo()

		#expect(info.domain == "example.social")
		#expect(await fake.requests.first?.headers["Authorization"] == nil)
	}

	@Test func fetchesAPostAndItsThread() async throws {
		let (client, fake) = makeClient()
		let post = String(decoding: try Fixture.data("status"), as: UTF8.self)
		await fake.respond(to: .get, "/api/v1/statuses/117789401372585919", json: post)
		await fake.respond(to: .get, "/api/v1/statuses/117789401372585919/context", json: #"{"ancestors": [\#(post)], "descendants": []}"#)

		let status = try await client.status(id: "117789401372585919")
		let context = try await client.context(ofStatus: status.id)

		#expect(status.id == "117789401372585919")
		#expect(context.ancestors.count == 1)
		#expect(context.descendants.isEmpty)
	}

	@Test func idsCannotChangeThePath() {
		#expect(MastodonClient.pathComponent("12/../admin?x") == "12%2F..%2Fadmin%3Fx")
		#expect(MastodonClient.pathComponent("117789401372585919") == "117789401372585919")
	}
}

@Suite struct MastodonClientPagingTests {
	@Test func homeTimelineReadsItemsAndCursors() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/timelines/home", json: try timelineJSON(), headers: [
			"link": #"<https://example.social/api/v1/timelines/home?limit=20&max_id=117789401284342086>; rel="next", <https://example.social/api/v1/timelines/home?limit=20&min_id=117789401372585919>; rel="prev""#,
		])

		let page = try await client.homeTimeline(limit: 20)

		#expect(page.items.map(\.id) == ["117789401372585919", "117789401284342086"])
		#expect(page.unreadableCount == 1)
		#expect(page.next?.url.query == "limit=20&max_id=117789401284342086")
		#expect(page.previous?.url.query == "limit=20&min_id=117789401372585919")
		#expect(await fake.requests.first?.url.query == "limit=20")
	}

	@Test func followingACursorRequestsItsURLAsGiven() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/timelines/home", json: "[]", headers: [
			"Link": #"<https://example.social/api/v1/timelines/home?max_id=5>; rel="next""#,
		])

		let first = try await client.homeTimeline()
		let next = try #require(first.next)
		let second = try await client.page(next)

		#expect(await fake.requests.last?.url == next.url)
		#expect(await fake.requests.last?.headers["Authorization"] == "Bearer secret-token")
		#expect(second.items.isEmpty)
	}

	@Test func linksToAnotherServerAreDropped() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/timelines/home", json: "[]", headers: [
			"Link": #"<https://evil.example/steal?max_id=5>; rel="next", <http://example.social/api/v1/timelines/home?min_id=9>; rel="prev""#,
		])

		let page = try await client.homeTimeline()

		#expect(page.next == nil)
		// Same host but plain http: a different origin, so dropped too.
		#expect(page.previous == nil)
	}

	@Test func noLinkHeaderMeansTheEnd() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/timelines/home", json: "[]")

		let page = try await client.homeTimeline()

		#expect(page.next == nil)
		#expect(page.previous == nil)
	}
}

@Suite struct LinkHeaderTests {
	private let base = URL(string: "https://example.social/api/v1/trends/statuses")!

	@Test func readsSeveralRelations() {
		let links = LinkHeader.parse(#"<https://example.social/a?x=1>; rel="next", <https://example.social/a?x=2>; rel="prev""#, relativeTo: base)
		#expect(links["next"]?.absoluteString == "https://example.social/a?x=1")
		#expect(links["prev"]?.absoluteString == "https://example.social/a?x=2")
	}

	@Test func handlesCommasInsideURLsAndUnquotedRel() {
		let links = LinkHeader.parse("<https://example.social/a?ids=1,2,3>; rel=next", relativeTo: base)
		#expect(links["next"]?.absoluteString == "https://example.social/a?ids=1,2,3")
	}

	@Test func resolvesRelativeURLs() {
		let links = LinkHeader.parse(#"</api/v1/trends/statuses?offset=2>; rel="next""#, relativeTo: base)
		#expect(links["next"]?.absoluteString == "https://example.social/api/v1/trends/statuses?offset=2")
	}

	@Test func ignoresGarbage() {
		#expect(LinkHeader.parse("nonsense; rel=next, <>", relativeTo: base)["next"] == nil)
	}

	@Test func originsCompareWithDefaultPorts() throws {
		let a = try #require(URL(string: "https://Example.social"))
		let b = try #require(URL(string: "https://example.social:443/api/v1"))
		let c = try #require(URL(string: "https://example.social:8443/api/v1"))
		#expect(a.hasSameOrigin(as: b))
		#expect(!a.hasSameOrigin(as: c))
	}
}

@Suite struct MastodonClientErrorTests {
	@Test(arguments: [
		(401, #"{"error":"The access token was revoked"}"#, MastodonError.unauthorized),
		(403, #"{"error":"Your login is currently disabled"}"#, .forbidden(serverMessage: "Your login is currently disabled")),
		(404, #"{"error":"Record not found"}"#, .notFound),
		(410, "", .notFound),
		(422, #"{"error":"This method requires an authenticated user"}"#, .unprocessable(serverMessage: "This method requires an authenticated user")),
		(503, "<html>Bad gateway</html>", .serverError(statusCode: 503)),
		(418, "", .unexpectedStatus(statusCode: 418, serverMessage: nil)),
	])
	func mapsStatusCodes(status: Int, body: String, expected: MastodonError) async {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/statuses/1", with: HTTPResponse(statusCode: status, body: Data(body.utf8)))
		await #expect(throws: expected) {
			try await client.status(id: "1")
		}
	}

	@Test func rateLimitCarriesTheResetTime() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/statuses/1", with: HTTPResponse(
			statusCode: 429,
			headers: ["x-ratelimit-reset": "2026-12-15T08:35:00.725Z"],
			body: Data(#"{"error":"Too many requests"}"#.utf8)
		))
		let reset = try #require(MastodonJSON.parseDate("2026-12-15T08:35:00.725Z"))
		await #expect(throws: MastodonError.rateLimited(retryAt: reset)) {
			try await client.status(id: "1")
		}
	}

	@Test func transportFailuresBecomeMastodonErrors() async {
		let (client, fake) = makeClient()
		await fake.fail(.get, "/api/v1/statuses/1", with: .offline)
		await #expect(throws: MastodonError.offline) {
			try await client.status(id: "1")
		}
	}

	@Test func unreadableJSONIsAnInvalidResponse() async {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/statuses/1", json: #"{"id": 1}"#)
		do {
			_ = try await client.status(id: "1")
			Issue.record("Expected an error")
		} catch let error as MastodonError {
			guard case .invalidResponse(let detail) = error else {
				Issue.record("Wrong error: \(error)")
				return
			}
			#expect(detail.hasPrefix("Status"))
		} catch {
			Issue.record("Wrong error type: \(error)")
		}
	}
}

@Suite struct MastodonErrorMessageTests {
	private let now = Date(timeIntervalSince1970: 1_797_323_878)

	@Test func everyMessageIsAWholeSentence() {
		let all: [MastodonError] = [
			.offline, .timedOut, .serverNotFound, .cannotConnect, .insecureConnection, .unauthorized,
			.forbidden(serverMessage: nil), .notFound, .rateLimited(retryAt: nil),
			.unprocessable(serverMessage: nil), .serverError(statusCode: 500),
			.unexpectedStatus(statusCode: 418, serverMessage: nil),
			.invalidResponse(detail: "x"), .connectionFailed(code: -1),
			.authorizationDenied, .authorizationFailed(serverMessage: nil),
		]
		for error in all {
			let message = error.message(now: now)
			#expect(message.first?.isUppercase == true, "\(error)")
			#expect(message.hasSuffix("."), "\(error)")
		}
	}

	@Test func serverMessagesGetAFullStop() {
		#expect(MastodonError.unprocessable(serverMessage: "Text can't be blank").message(now: now) == "Text can't be blank.")
		#expect(MastodonError.forbidden(serverMessage: "  ").message(now: now) == "The server doesn't allow this.")
	}

	@Test func rateLimitSaysHowLongToWait() {
		let soon = MastodonError.rateLimited(retryAt: now.addingTimeInterval(30)).message(now: now)
		let later = MastodonError.rateLimited(retryAt: now.addingTimeInterval(4 * 60 + 10)).message(now: now)
		#expect(soon.hasSuffix("Try again in a minute."))
		#expect(later.hasSuffix("Try again in 5 minutes."))
	}

	@Test func detailsForLogsAreNotSpoken() {
		#expect(!MastodonError.invalidResponse(detail: "keyNotFound").message(now: now).contains("keyNotFound"))
	}
}

@Suite struct MarkerTests {
	private let server = URL(string: "https://example.social")!

	/// The shape someplace.social returned on 2026-12-15 (glitch-soc 5.0).
	private let markersJSON = #"""
		{"notifications":{"last_read_id":"171250","version":5559,"updated_at":"2026-12-14T20:42:17.317Z"},
		"home":{"last_read_id":"117789906696721466","version":26111,"updated_at":"2026-12-15T10:47:49.455Z"}}
		"""#

	@Test func readsMarkers() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/markers", json: markersJSON)
		let client = MastodonClient(instance: server, accessToken: "t", transport: transport)
		let markers = try await client.markers([.home, .notifications])
		#expect(markers["home"]?.lastReadID == "117789906696721466")
		#expect(markers["home"]?.version == 26111)
		#expect(markers["notifications"]?.lastReadID == "171250")
		let query = await transport.requests.first?.url.query?.removingPercentEncoding
		#expect(query == "timeline[]=home&timeline[]=notifications")
	}

	@Test func savesAMarker() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .post, "/api/v1/markers", json: #"{"home":{"last_read_id":"42","version":2,"updated_at":"2026-12-15T11:00:00.000Z"}}"#)
		let client = MastodonClient(instance: server, accessToken: "t", transport: transport)
		let saved = try await client.saveMarker(.home, lastReadID: "42")
		#expect(saved?.lastReadID == "42")
		let body = await transport.requests.first.map { String(decoding: $0.body ?? Data(), as: UTF8.self) }
		#expect(body == "home%5Blast_read_id%5D=42")
	}

	@Test func aConflictIsATypedError() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .post, "/api/v1/markers", json: #"{"error":"Conflict during update, please try again"}"#, status: 409)
		let client = MastodonClient(instance: server, accessToken: "t", transport: transport)
		await #expect(throws: MastodonError.unexpectedStatus(statusCode: 409, serverMessage: "Conflict during update, please try again")) {
			try await client.saveMarker(.home, lastReadID: "42")
		}
	}

	@Test func timelinePagesAroundAPost() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/timelines/home", json: "[]")
		let client = MastodonClient(instance: server, accessToken: "t", transport: transport)
		_ = try await client.homeTimeline(limit: 40, maxID: "100")
		_ = try await client.homeTimeline(minID: "100")
		let queries = await transport.requests.map { $0.url.query ?? "" }
		#expect(queries == ["limit=40&max_id=100", "min_id=100"])
	}
}

@Suite struct ProfileEndpointTests {
	private let server = URL(string: "https://home.example")!

	@Test func readsAnAccountsPostsWithoutReplies() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/accounts/7/statuses", json: "[]")
		_ = try await MastodonClient(instance: server, transport: transport).accountStatuses(id: "7", limit: 40, maxID: "100")
		let queries = await transport.requests.map { $0.url.query ?? "" }
		#expect(queries == ["limit=40&max_id=100&exclude_replies=true"])
	}

	@Test func filtersAnAccountsPosts() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/accounts/7/statuses", json: "[]")
		_ = try await MastodonClient(instance: server, transport: transport).accountStatuses(id: "7", excludeReplies: false, excludeReblogs: true, onlyMedia: true)
		let queries = await transport.requests.map { $0.url.query ?? "" }
		#expect(queries == ["exclude_reblogs=true&only_media=true"])
	}

	@Test func updatesTheProfile() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .patch, "/api/v1/accounts/update_credentials", json: try TestFixtures.text("live-verify-credentials", extension: "json"))
		let update = ProfileUpdate(
			displayName: "Alice",
			note: "Hi & bye",
			fields: [ProfileUpdate.Field(name: "Pronouns", value: "she/her")],
			locked: false,
			bot: true,
			discoverable: true
		)
		let account = try await MastodonClient(instance: server, transport: transport).updateProfile(update)
		#expect(account.source?.note?.isEmpty == false)
		let request = try #require(await transport.requests.first)
		#expect(request.method == .patch)
		let body = String(decoding: request.body ?? Data(), as: UTF8.self)
		#expect(body == "display_name=Alice&note=Hi%20%26%20bye&locked=false&bot=true&discoverable=true&fields_attributes%5B0%5D%5Bname%5D=Pronouns&fields_attributes%5B0%5D%5Bvalue%5D=she%2Fher")
	}

	@Test func removingEveryFieldSendsAnEmptyOne() {
		let update = ProfileUpdate(displayName: "A", note: "", fields: [], locked: false, bot: false, discoverable: false)
		#expect(update.formFields.suffix(2).map(\.0) == ["fields_attributes[0][name]", "fields_attributes[0][value]"])
		#expect(update.formFields.suffix(2).map(\.1) == ["", ""])
	}

	@Test func followsMutesAndBlocks() async throws {
		let transport = FakeTransport()
		let answer = #"{"id":"7","following":true,"showing_reblogs":false,"notifying":true,"followed_by":false,"blocking":false,"muting":false}"#
		for path in ["follow", "unfollow", "mute", "block"] {
			await transport.respond(to: .post, "/api/v1/accounts/7/\(path)", json: answer)
		}
		await transport.respond(to: .get, "/api/v1/accounts/relationships", json: "[\(answer)]")
		let client = MastodonClient(instance: server, transport: transport)
		let found = try await client.relationship(accountID: "7")
		#expect(found?.showingReblogs == false)
		#expect(found?.notifying == true)
		_ = try await client.follow(accountID: "7", reblogs: false)
		_ = try await client.follow(accountID: "7")
		_ = try await client.perform(.mute, accountID: "7")
		_ = try await client.perform(.block, accountID: "7")
		let requests = await transport.requests
		#expect(requests[0].url.query == "id%5B%5D=7" || requests[0].url.query == "id[]=7")
		#expect(requests.dropFirst().map(\.url.path) == ["/api/v1/accounts/7/follow", "/api/v1/accounts/7/follow", "/api/v1/accounts/7/mute", "/api/v1/accounts/7/block"])
		#expect(String(decoding: requests[1].body ?? Data(), as: UTF8.self) == "reblogs=false")
		#expect(String(decoding: requests[2].body ?? Data(), as: UTF8.self) == "")
	}

	@Test func searchesOneKindFromAnOffset() async throws {
		let transport = FakeTransport()
		let post = try TestFixtures.text("live-status", extension: "json")
		await transport.respond(to: .get, "/api/v2/search", json: #"{"accounts":[],"statuses":[\#(post),{"id":"broken"}],"hashtags":[{"name":"swift","url":"https://home.example/tags/swift"}]}"#)
		let results = try await MastodonClient(instance: server, transport: transport).search("swift", kind: .statuses, offset: 20)
		#expect(results.statuses.count == 1)
		#expect(results.hashtags.map(\.name) == ["swift"])
		let queries = await transport.requests.map { $0.url.query ?? "" }
		#expect(queries == ["q=swift&resolve=true&limit=20&type=statuses&offset=20"])
	}

	@Test func aSearchWithoutSomeKindsIsEmptyThere() throws {
		let results = try MastodonJSON.decoder().decode(SearchResults.self, from: Data(#"{"accounts":[]}"#.utf8))
		#expect(results.statuses.isEmpty)
		#expect(results.hashtags.isEmpty)
	}

	@Test func multipartBodiesAreWellFormed() {
		let form = MultipartForm(
			fields: [("description", "A cat")],
			files: [(name: "file", file: FileUpload(data: Data("JPEG".utf8), filename: "a\"b.jpg", mimeType: "image/jpeg"))],
			boundary: "XYZ"
		)
		let body = String(decoding: form.body, as: UTF8.self)
		#expect(body == "--XYZ\r\nContent-Disposition: form-data; name=\"description\"\r\n\r\nA cat\r\n--XYZ\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a_b.jpg\"\r\nContent-Type: image/jpeg\r\n\r\nJPEG\r\n--XYZ--\r\n")
		#expect(form.contentType == "multipart/form-data; boundary=XYZ")
	}

	@Test func uploadsMediaAndWaitsForProcessing() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .post, "/api/v2/media", json: #"{"id":"m1","type":"image","url":null}"#, status: 202)
		await transport.respond(to: .get, "/api/v1/media/m1", json: #"{"id":"m1","type":"image","url":"https://home.example/m1.jpg"}"#)
		let client = MastodonClient(instance: server, transport: transport)
		let file = FileUpload(data: Data([1]), filename: "p.jpg", mimeType: "image/jpeg")
		let attachment = try await client.uploadMedia(file, description: "A cat", pollInterval: .milliseconds(1))
		#expect(attachment.url != nil)
		let requests = await transport.requests
		#expect(requests.map(\.url.path) == ["/api/v2/media", "/api/v1/media/m1"])
		#expect(requests[0].headers["Content-Type"]?.hasPrefix("multipart/form-data; boundary=") == true)
	}

	@Test func postsCarryTheirMedia() {
		let post = NewPost(text: "Hi", mediaIDs: ["1", "2"])
		#expect(post.formFields.filter { $0.0 == "media_ids[]" }.map(\.1) == ["1", "2"])
	}

	@Test func aNewProfilePictureGoesAsMultipart() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .patch, "/api/v1/accounts/update_credentials", json: try TestFixtures.text("live-verify-credentials", extension: "json"))
		var update = ProfileUpdate(displayName: "A", note: "", fields: [], locked: false, bot: false, discoverable: false)
		update.avatar = FileUpload(data: Data([1]), filename: "avatar.jpg", mimeType: "image/jpeg")
		update.avatarDescription = "Me"
		_ = try await MastodonClient(instance: server, transport: transport).updateProfile(update)
		let request = try #require(await transport.requests.first)
		#expect(request.headers["Content-Type"]?.hasPrefix("multipart/form-data") == true)
		let body = String(decoding: request.body ?? Data(), as: UTF8.self)
		#expect(body.contains("name=\"avatar\"; filename=\"avatar.jpg\""))
		#expect(body.contains("name=\"avatar_description\"\r\n\r\nMe\r\n"))
	}

	@Test func readsFollowersAndFollowing() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/accounts/7/followers", json: "[]")
		await transport.respond(to: .get, "/api/v1/accounts/7/following", json: "[]")
		let client = MastodonClient(instance: server, transport: transport)
		_ = try await client.followers(accountID: "7", limit: 80)
		_ = try await client.following(accountID: "7")
		let paths = await transport.requests.map(\.url.path)
		#expect(paths == ["/api/v1/accounts/7/followers", "/api/v1/accounts/7/following"])
	}

	@Test func readsWhoBoostedAndFavourited() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/statuses/9/reblogged_by", json: "[]")
		await transport.respond(to: .get, "/api/v1/statuses/9/favourited_by", json: "[]")
		let client = MastodonClient(instance: server, transport: transport)
		_ = try await client.rebloggedBy(statusID: "9", limit: 80)
		_ = try await client.favouritedBy(statusID: "9")
		let paths = await transport.requests.map(\.url.path)
		#expect(paths == ["/api/v1/statuses/9/reblogged_by", "/api/v1/statuses/9/favourited_by"])
	}
}

private final class Rejections: @unchecked Sendable {
	private let lock = NSLock()
	private(set) var tokens: [String] = []
	func add(_ token: String) { lock.withLock { tokens.append(token) } }
}

@Suite struct LoginWatchingTransportTests {
	private let server = URL(string: "https://home.example")!

	@Test func reportsARejectedLoginOnce() async throws {
		let fake = FakeTransport()
		await fake.respond(to: .get, "/api/v1/timelines/home", json: #"{"error":"The access token was revoked"}"#, status: 401)
		let rejections = Rejections()
		let transport = LoginWatchingTransport(fake) { rejections.add($0) }
		let client = MastodonClient(instance: server, accessToken: "secret", transport: transport)
		await #expect(throws: MastodonError.unauthorized) {
			_ = try await client.homeTimeline()
		}
		#expect(rejections.tokens == ["secret"])
	}

	@Test func ignoresRequestsWithoutALogin() async throws {
		let fake = FakeTransport()
		await fake.respond(to: .get, "/api/v1/timelines/home", json: "{}", status: 401)
		let rejections = Rejections()
		let transport = LoginWatchingTransport(fake) { rejections.add($0) }
		_ = try? await MastodonClient(instance: server, transport: transport).homeTimeline()
		#expect(rejections.tokens.isEmpty)
	}
}

@Suite struct StatusActionTests {
	@Test func favouritesThroughItsOwnPath() async throws {
		let fake = FakeTransport()
		let status = try TestFixtures.text("status", extension: "json")
		await fake.respond(to: .post, "/api/v1/statuses/42/favourite", json: status)
		let client = MastodonClient(instance: URL(string: "https://home.example")!, accessToken: "secret", transport: fake)
		_ = try await client.perform(.favourite, statusID: "42")
		let request = try #require(await fake.requests.first)
		#expect(request.method == .post)
		#expect(request.url.path == "/api/v1/statuses/42/favourite")
	}
}

@Suite struct PublishTests {
	@Test func sendsTheReplyWithItsKey() async throws {
		let fake = FakeTransport()
		await fake.respond(to: .post, "/api/v1/statuses", json: try TestFixtures.text("status", extension: "json"))
		let client = MastodonClient(instance: URL(string: "https://home.example")!, accessToken: "secret", transport: fake)
		_ = try await client.publish(NewPost(text: "Hi & bye", inReplyToID: "7", visibility: .private, spoilerText: "CW", language: "en"), idempotencyKey: "key-1")
		let request = try #require(await fake.requests.first)
		#expect(request.headers["Idempotency-Key"] == "key-1")
		let body = String(decoding: request.body ?? Data(), as: UTF8.self)
		#expect(body == "status=Hi%20%26%20bye&visibility=private&in_reply_to_id=7&spoiler_text=CW&language=en")
	}
}

@Suite struct PushSubscriptionTests {
	private let answer = #"{"id":328183,"endpoint":"https://push.example/relay-to/app/production/abc/sub1","standard":true,"alerts":{"mention":true,"status":false,"reblog":true,"follow":true,"favourite":false,"poll":false},"policy":"followed","server_key":"BCk-QqERU0q-CfYZjcuB6lnyyOYfJ2AifKqfeGIm7Z-HiTU5T9eTG5GxVA0_OH5mMlI4UkkDTpaZwozy0TzdZ2M="}"#

	@Test func subscribesWithKeysAndEveryKindOnOrOff() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .post, "/api/v1/push/subscription", json: answer)
		let request = PushSubscriptionRequest(
			endpoint: URL(string: "https://push.example/relay-to/app/production/abc/sub1")!,
			publicKey: Data([4, 1, 2]),
			authSecret: Data([0xFB, 0xFF]),
			alerts: [.mention, .reblog],
			policy: .all
		)
		let subscription = try await client.subscribePush(request)
		#expect(subscription.id == "328183")
		#expect(subscription.alerts == [.mention, .reblog, .follow])
		#expect(subscription.policy == .followed)
		#expect(subscription.standard == true)
		let body = String(decoding: try #require(await fake.requests.first?.body), as: UTF8.self)
		#expect(body.contains("subscription%5Bkeys%5D%5Bp256dh%5D=BAEC"))
		#expect(body.contains("subscription%5Bkeys%5D%5Bauth%5D=-_8&"))
		#expect(body.contains("subscription%5Bstandard%5D=true"))
		#expect(body.contains("data%5Balerts%5D%5Bmention%5D=true"))
		#expect(body.contains("data%5Balerts%5D%5Bfavourite%5D=false"))
		#expect(body.hasSuffix("data%5Bpolicy%5D=all"))
	}

	@Test func noSubscriptionIsNil() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .get, "/api/v1/push/subscription", json: #"{"error":"Record not found"}"#, status: 404)
		#expect(try await client.pushSubscription() == nil)
	}

	@Test func updatesAndUnsubscribes() async throws {
		let (client, fake) = makeClient()
		await fake.respond(to: .put, "/api/v1/push/subscription", json: answer)
		await fake.respond(to: .delete, "/api/v1/push/subscription", json: "{}")
		_ = try await client.updatePush(alerts: [.follow], policy: .follower)
		try await client.unsubscribePush()
		let requests = await fake.requests
		#expect(requests.map(\.method) == [.put, .delete])
		let body = String(decoding: requests[0].body ?? Data(), as: UTF8.self)
		#expect(!body.contains("subscription%5B"))
		#expect(body.contains("data%5Balerts%5D%5Bfollow%5D=true"))
	}

	@Test func base64URLRoundTrips() {
		let data = Data([0xFB, 0xFF, 0x00, 0x10])
		#expect(Base64URL.encode(data) == "-_8AEA")
		#expect(Base64URL.decode("-_8AEA") == data)
		#expect(Base64URL.decode("+/8AEA==") == data)
	}
}

@Suite struct NewPostQuoteTests {
	@Test func sendsTheQuotedPostsID() {
		let fields = NewPost(text: "Look", quotedStatusID: "42").formFields
		#expect(fields.contains { $0 == ("quoted_status_id", "42") })
		#expect(!NewPost(text: "Look").formFields.contains { $0.0 == "quoted_status_id" })
	}

	@Test func sendsAPoll() {
		let fields = NewPost(text: "Which?", poll: NewPoll(options: ["Tea", "Coffee"], expiresIn: 3600, multiple: false)).formFields
		#expect(fields.filter { $0.0 == "poll[options][]" }.map(\.1) == ["Tea", "Coffee"])
		#expect(fields.contains { $0 == ("poll[expires_in]", "3600") })
		#expect(fields.contains { $0 == ("poll[multiple]", "false") })
	}
}
