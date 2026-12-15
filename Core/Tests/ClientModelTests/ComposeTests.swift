import Foundation
import MastodonAPI
import Testing
import TestFixtures
@testable import ClientModel

private final class Sent: @unchecked Sendable {
	private let lock = NSLock()
	private var list: [(NewPost, String)] = []
	var all: [(NewPost, String)] { lock.withLock { list } }
	func add(_ post: NewPost, _ key: String) { lock.withLock { list.append((post, key)) } }
}

@MainActor
@Suite struct ComposeTests {
	private func status() throws -> Status {
		try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data("status"))
	}

	private func services(_ sent: Sent, answer: Status, fail: MastodonError? = nil) -> ComposeModel.Services {
		ComposeModel.Services(
			publish: { post, key in
				sent.add(post, key)
				if let fail { throw fail }
				return answer
			},
			limits: { throw MastodonError.notFound }
		)
	}

	@Test func aReplyStartsWithTheirHandlesButNotYours() throws {
		var post = try status().displayed
		post.mentions = []
		post.visibility = .private
		post.spoilerText = "Spoilers"
		let model = ComposeModel(replyingTo: post, ownAcct: "me", services: services(Sent(), answer: post))
		#expect(model.text == "@\(post.account.acct) ")
		#expect(model.visibility == .private)
		#expect(model.hasContentWarning)
		#expect(model.contentWarning == "Spoilers")
		#expect(model.title.hasPrefix("Reply to "))

		let own = ComposeModel(replyingTo: post, ownAcct: post.account.acct, services: services(Sent(), answer: post))
		#expect(own.text.isEmpty)
	}

	@Test func aReplyIsNeverMorePublicThanThePost() {
		#expect(ComposeModel.moreRestricted(.unlisted, than: .public) == .unlisted)
		#expect(ComposeModel.moreRestricted(.public, than: .private) == .private)
	}

	@Test func countsLikeTheServer() {
		#expect(ComposeModel.length(of: "Hello", urlLength: 23) == 5)
		#expect(ComposeModel.length(of: "See https://example.com/a/very/long/path/indeed", urlLength: 23) == 4 + 23)
		#expect(ComposeModel.length(of: "@alice@mastodon.social hi", urlLength: 23) == "@alice hi".count)
	}

	@Test func sendsOnceAndKeepsTheKeyForARetry() async throws {
		let sent = Sent()
		let post = try status()
		let model = ComposeModel(ownAcct: "me", services: services(sent, answer: post, fail: .timedOut))
		#expect(!model.canSend)
		model.text = "Hello"
		model.hasContentWarning = true
		model.contentWarning = "CW"
		#expect(model.remaining == 500 - 5 - 2)
		#expect(await model.send() == nil)
		guard case .failed(let message) = model.phase else {
			Issue.record("Expected a failure")
			return
		}
		#expect(message.hasPrefix("Couldn't send."))
		await model.send()
		#expect(sent.all.count == 2)
		#expect(sent.all[0].1 == sent.all[1].1)
		#expect(sent.all[0].0 == NewPost(text: "Hello", visibility: .public, spoilerText: "CW"))
	}

	@Test func describesWhatsLeft() {
		let model = ComposeModel(ownAcct: "me", services: ComposeModel.Services(publish: { _, _ in throw MastodonError.notFound }, limits: { throw MastodonError.notFound }))
		model.text = String(repeating: "a", count: 499)
		#expect(model.remainingDescription == "1 character left.")
		model.text = String(repeating: "a", count: 503)
		#expect(model.remainingDescription == "3 characters too many.")
		#expect(!model.canSend)
	}
}
