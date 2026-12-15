import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

private final class Asked: @unchecked Sendable {
	private let lock = NSLock()
	private(set) var calls: [String] = []
	func add(_ call: String) { lock.withLock { calls.append(call) } }
}

@MainActor
@Suite struct SearchModelTests {
	private let alice: Account
	private let post: Status

	init() throws {
		alice = try MastodonJSON.decoder().decode(Account.self, from: TestFixtures.data("live-verify-credentials"))
		post = try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data("live-status"))
	}

	private func accounts(_ count: Int) -> [Account] {
		(0..<count).map { index in
			var copy = alice
			copy.id = "a\(index)"
			return copy
		}
	}

	@Test func anEmptyQueryAsksNothing() async {
		let asked = Asked()
		let model = SearchModel { query, _, _, _ in
			asked.add(query)
			return SearchResults()
		}
		model.query = "   "
		await model.search()
		#expect(model.phase == .idle)
		#expect(asked.calls.isEmpty)
	}

	@Test func allShowsEveryKindAndSaysHowMany() async throws {
		let alice = alice, post = post
		let model = SearchModel { _, kind, _, _ in
			#expect(kind == nil)
			return SearchResults(accounts: [alice], statuses: [post, post], hashtags: [Tag(name: "swift", url: nil)])
		}
		model.query = " swift "
		await model.search()
		#expect(model.phase == .loaded)
		#expect(model.searched == "swift")
		#expect(!model.hasMore)
		#expect(model.summary == "1 person, 1 hashtag and 2 posts.")
	}

	@Test func nothingFoundSaysSo() async {
		let model = SearchModel { _, _, _, _ in SearchResults() }
		model.query = "zzz"
		await model.search()
		#expect(model.isEmpty)
		#expect(model.summary == "No results.")
	}

	@Test func oneKindPagesOn() async throws {
		let asked = Asked()
		let first = accounts(2)
		var later = accounts(3)
		later[0].id = "a1" // already shown
		let second = later
		let model = SearchModel(pageSize: 2) { _, kind, offset, _ in
			asked.add("\(kind?.rawValue ?? "all") \(offset)")
			return SearchResults(accounts: offset == 0 ? first : second)
		}
		model.query = "alice"
		model.scope = .people
		await model.search()
		#expect(model.hasMore)
		await model.loadMore()
		#expect(model.accounts.map(\.id) == ["a0", "a1", "a2"])
		#expect(asked.calls == ["accounts 0", "accounts 2"])
	}

	@Test func aFailureSaysWhy() async {
		let model = SearchModel { _, _, _, _ in throw MastodonError.offline }
		model.query = "swift"
		await model.search()
		#expect(model.phase == .failed(MastodonError.offline.message))
	}
}
