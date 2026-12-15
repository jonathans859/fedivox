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
		#expect(detail.context == ["Replying to bob@other.example."])
		#expect(detail.contentWarning == "Flashing lights")
		#expect(detail.startsHidden)
		#expect(detail.paragraphs == ["Our new #accessibility video is out, @bob! :wave:"])
		#expect(detail.links.map(\.title) == ["#accessibility", "@bob"])
		#expect(detail.media.map(\.label) == ["Video, 1 minute 24 seconds: A screen reader user scrolls through a timeline."])
		#expect(detail.poll?.options == ["Yes, 70%, your vote", "No, 30%"])
		#expect(detail.poll?.summary == "10 people, ends in 23 hours.")
		#expect(detail.card?.title == "Timeline tour, Video Example")
		#expect(detail.url?.absoluteString == "https://example.social/@alice/117789401372585919")
	}

	@Test func factsSayWhenWhoCanSeeItAndTheCounts() throws {
		let facts = PostDetail(status: try status("status"), in: environment()).facts
		#expect(facts.count == 4)
		#expect(facts[0].hasPrefix("Posted Dec 15, 2026"))
		#expect(facts[1].hasPrefix("Edited Dec 15, 2026"))
		#expect(facts[2] == "Public.")
		#expect(facts[3] == "2 replies, 5 boosts, 11 favourites, 1 quote.")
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
		#expect(detail.paragraphs == ["First.", "Second\nline."])
	}

	@Test func aBoostSaysWhoBoostedAndShowsTheQuote() throws {
		let detail = PostDetail(status: try status("status-boost-of-quote"), in: environment())
		#expect(detail.context.first?.hasPrefix("Boosted by ") == true)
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
		let facts = PostDetail(status: post, in: environment()).facts
		#expect(facts.count == 2)
		#expect(facts[1] == "Unlisted.")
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
		let model = PostDetailModel(status: try status("status"), loadContext: { try calls.load($0) })
		#expect(model.threadPhase == .loading)
		await model.loadThread()
		#expect(model.threadPhase == .loaded)
		#expect(model.ancestors.count == 2)
		#expect(model.descendants.count == 1)
		await model.loadThread()
		#expect(calls.ids == ["117789401372585919"])
	}

	@Test func aPostOutsideAnyThreadLoadsNothing() async throws {
		var post = try status("status")
		post.inReplyToID = nil
		post.repliesCount = 0
		let calls = ContextCalls()
		let model = PostDetailModel(status: post, loadContext: { try calls.load($0) })
		#expect(model.threadPhase == .loaded)
		await model.loadThread()
		#expect(calls.ids.isEmpty)
	}

	@Test func aFailureCanBeRetried() async throws {
		let calls = ContextCalls()
		calls.fail = true
		let model = PostDetailModel(status: try status("status"), loadContext: { try calls.load($0) })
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
		let model = PostDetailModel(status: boost, loadContext: { try calls.load($0) })
		await model.loadThread()
		#expect(calls.ids == [shown.id])
	}
}
