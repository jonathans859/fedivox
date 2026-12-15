import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

/// status.json was posted at 2026-12-15 08:37:58 UTC.
private let posted = Date(timeIntervalSince1970: 1_797_323_878)

private func environment(_ settings: TextSettings = .default) -> TextEnvironment {
	TextEnvironment(
		settings: settings,
		now: posted.addingTimeInterval(4 * 60),
		locale: Locale(identifier: "en_US"),
		timeZone: TimeZone(identifier: "UTC") ?? .current
	)
}

private func status(_ name: String) throws -> Status {
	try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data(name))
}

@Suite struct PostDetailTests {
	@Test func readsThePostPieceByPiece() throws {
		let detail = PostDetail(status: try status("status"), in: environment())
		#expect(detail.author == "Alice, alice")
		#expect(detail.replyTo == "Replying to bob@other.example.")
		#expect(detail.booster == nil)
		#expect(detail.authorAccount.id == "1001")
		#expect(detail.contentWarning == "Flashing lights")
		#expect(detail.startsHidden)
		#expect(detail.paragraphs.map(\.text) == ["Our new #accessibility video is out, @bob! :wave:"])
		#expect(detail.paragraphs.first?.links.map(\.title) == ["#accessibility", "@bob"])
		#expect(detail.media.map(\.label) == ["Video, 1 minute 24 seconds: A screen reader user scrolls through a timeline."])
		#expect(detail.poll?.options.map(\.text) == ["Yes, 70%, your vote", "No, 30%"])
		#expect(detail.poll?.options.first?.share == 0.7)
		#expect(detail.poll?.options.first?.isOwnVote == true)
		#expect(detail.media.first?.plays == true)
		#expect(detail.poll?.summary == "10 people, ends in 23 hours.")
		#expect(detail.card?.title == "Timeline tour, Video Example")
		#expect(detail.url?.absoluteString == "https://example.social/@alice/117789401372585919")
	}

	@Test func factsSayWhenAndWhoCanSeeIt() throws {
		let facts = PostDetail(status: try status("status"), in: environment()).facts
		#expect(facts.count == 3)
		#expect(facts[0].hasPrefix("Posted Dec 15, 2026"))
		#expect(facts[1].hasPrefix("Edited Dec 15, 2026"))
		#expect(facts[2] == "Public.")
	}

	@Test func countsAreRowsOfTheirOwn() throws {
		let detail = PostDetail(status: try status("status"), in: environment())
		#expect(detail.replies == "2 replies")
		#expect(detail.boosts == PostDetail.Reaction(text: "5 boosts", count: 5))
		#expect(detail.favourites == PostDetail.Reaction(text: "11 favourites", count: 11))
		#expect(detail.quotes == "1 quote")
	}

	@Test func theReaderCanChooseToSeeTextAtOnce() throws {
		let detail = PostDetail(status: try status("status"), in: environment(TextSettings(contentWarnings: .warningAndText)))
		#expect(!detail.startsHidden)
		#expect(detail.contentWarning == "Flashing lights")
	}

	@Test func paragraphsAreSeparate() throws {
		var post = try status("status")
		post.content = "<p>First.</p><p>Second<br>line.</p>"
		post.mentions = []
		let detail = PostDetail(status: post, in: environment())
		#expect(detail.paragraphs.map(\.text) == ["First.", "Second\nline."])
	}

	@Test func aBoostSaysWhoBoostedAndShowsTheQuote() throws {
		let detail = PostDetail(status: try status("status-boost-of-quote"), in: environment())
		#expect(detail.booster?.hasPrefix("Boosted by ") == true)
		#expect(detail.boosterAccount != nil)
		#expect(detail.quote?.status != nil)
		#expect(detail.quote?.label.hasPrefix("Quoting ") == true)
	}

	@Test func aPublicPostWithoutCountsHasOnlyTheBasics() throws {
		var post = try status("status")
		post.repliesCount = 0
		post.reblogsCount = 0
		post.favouritesCount = 0
		post.quotesCount = nil
		post.editedAt = nil
		post.visibility = .unlisted
		let detail = PostDetail(status: post, in: environment())
		#expect(detail.facts.count == 2)
		#expect(detail.facts[1] == "Unlisted.")
		#expect(detail.replies == "No replies")
		#expect(detail.boosts.text == "No boosts")
		#expect(detail.favourites.text == "No favourites")
		#expect(detail.quotes == nil)
	}
}

private final class ContextCalls: @unchecked Sendable {
	private let lock = NSLock()
	private(set) var ids: [String] = []
	var fail = false
	func load(_ id: String) throws -> StatusContext {
		lock.withLock { ids.append(id) }
		if fail { throw MastodonError.offline }
		return try MastodonJSON.decoder().decode(StatusContext.self, from: TestFixtures.data("live-context"))
	}
}

@MainActor
@Suite struct PostDetailModelTests {
	@Test func loadsTheThreadOnce() async throws {
		let calls = ContextCalls()
		let model = PostDetailModel(status: try status("status"), loadContext: { try calls.load($0) }, loadStatus: { _ in throw MastodonError.offline })
		#expect(model.threadPhase == .loading)
		await model.loadThread()
		#expect(model.threadPhase == .loaded)
		#expect(model.ancestors.count == 2)
		#expect(model.descendants.count == 1)
		await model.loadThread()
		#expect(calls.ids == ["117789401372585919"])
	}

	@Test func theRepliesHeadingCountsRepliesToRepliesApart() async throws {
		var post = try status("status")
		let context = try MastodonJSON.decoder().decode(StatusContext.self, from: TestFixtures.data("live-context"))
		guard var reply = context.descendants.first else {
			Issue.record("expected a reply")
			return
		}
		post.id = "1"
		reply.id = "2"
		reply.inReplyToID = "1"
		var deeper = reply
		deeper.id = "3"
		deeper.inReplyToID = "2"
		let thread = StatusContext(ancestors: [], descendants: [reply, deeper, deeper])
		let model = PostDetailModel(status: post, loadContext: { _ in thread }, loadStatus: { _ in throw MastodonError.offline })
		await model.loadThread()
		#expect(model.repliesHeading == "1 reply and 2 replies to them")
	}

	@Test func refreshingUpdatesTheCountsAndKeepsTheBoost() async throws {
		let boost = try status("status-boost-of-quote")
		guard var fresh = boost.reblog?.value else {
			Issue.record("expected a boost")
			return
		}
		fresh.favouritesCount = 99
		let updated = fresh
		let model = PostDetailModel(status: boost, loadContext: { _ in StatusContext(ancestors: [], descendants: []) }, loadStatus: { _ in updated })
		await model.refresh()
		#expect(model.status.reblog?.value.favouritesCount == 99)
		#expect(model.status.id == boost.id)
	}

	@Test func countsComeFromThePostsOwnServer() async throws {
		let post = try status("status")
		var local = post
		local.reblogsCount = 2
		var original = post
		original.reblogsCount = 9
		original.favouritesCount = 30
		let fromHere = local
		let fromThere = original
		let model = PostDetailModel(
			status: post,
			loadContext: { _ in StatusContext(ancestors: [], descendants: []) },
			loadStatus: { _ in fromHere },
			loadOriginal: { fromThere }
		)
		await model.refresh()
		#expect(model.status.reblogsCount == 9)
		#expect(model.status.favouritesCount == 30)
	}

	@Test func aDeletedPostSaysSo() async throws {
		let post = try status("status")
		let model = PostDetailModel(status: post, loadContext: { _ in StatusContext(ancestors: [], descendants: []) }, loadStatus: { _ in throw MastodonError.notFound })
		await model.refresh()
		#expect(model.isDeleted)
		#expect(model.status == post)
	}

	@Test func beingOfflineKeepsThePost() async throws {
		let post = try status("status")
		let model = PostDetailModel(status: post, loadContext: { _ in StatusContext(ancestors: [], descendants: []) }, loadStatus: { _ in throw MastodonError.offline })
		await model.refresh()
		#expect(!model.isDeleted)
	}

	@Test func aPostOutsideAnyThreadLoadsNothing() async throws {
		var post = try status("status")
		post.inReplyToID = nil
		post.repliesCount = 0
		let calls = ContextCalls()
		let model = PostDetailModel(status: post, loadContext: { try calls.load($0) }, loadStatus: { _ in throw MastodonError.offline })
		#expect(model.threadPhase == .loaded)
		await model.loadThread()
		#expect(calls.ids.isEmpty)
	}

	@Test func aFailureCanBeRetried() async throws {
		let calls = ContextCalls()
		calls.fail = true
		let model = PostDetailModel(status: try status("status"), loadContext: { try calls.load($0) }, loadStatus: { _ in throw MastodonError.offline })
		await model.loadThread()
		guard case .failed(let message) = model.threadPhase else {
			Issue.record("expected a failure")
			return
		}
		#expect(!message.isEmpty)
		calls.fail = false
		await model.loadThread()
		#expect(model.threadPhase == .loaded)
	}

	@Test func aBoostLoadsTheBoostedPostsThread() async throws {
		var boost = try status("status-boost-of-quote")
		guard var shown = boost.reblog?.value else {
			Issue.record("expected a boost")
			return
		}
		shown.repliesCount = 1
		boost.reblog = Indirect(shown)
		let calls = ContextCalls()
		let model = PostDetailModel(status: boost, loadContext: { try calls.load($0) }, loadStatus: { _ in throw MastodonError.offline })
		await model.loadThread()
		#expect(calls.ids == [shown.id])
	}
}
