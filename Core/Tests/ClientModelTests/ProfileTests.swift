import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel
@testable import MastodonAPI

private let now = Date(timeIntervalSince1970: 1_797_323_878) // 2026-12-15

private func environment() -> TextEnvironment {
	TextEnvironment(now: now, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC") ?? .current)
}

private func account() throws -> Account {
	var account = try MastodonJSON.decoder().decode(Account.self, from: TestFixtures.data("live-verify-credentials"))
	account.displayName = "Alice"
	account.note = "<p>Hello, I like <a href=\"https://home.example/tags/swift\" class=\"mention hashtag\" rel=\"tag\">#<span>swift</span></a>.</p><p>Second paragraph.</p>"
	account.fields = [
		Account.Field(name: "Website", value: "<a href=\"https://alice.example\" rel=\"me\"><span class=\"invisible\">https://</span><span>alice.example</span></a>", verifiedAt: now),
		Account.Field(name: "Pronouns", value: "she/her", verifiedAt: nil),
	]
	return account
}

@Suite struct ProfileDetailTests {
	@Test func readsTheProfile() throws {
		let detail = ProfileDetail(account: try account(), server: "home.example", in: environment())
		#expect(detail.name == "Alice")
		#expect(detail.handle == "user1@home.example")
		#expect(detail.notes == ["Approves followers by hand."])
		#expect(detail.bio == ["Hello, I like #swift.", "Second paragraph."])
		#expect(detail.fields == ["Website: alice.example, verified.", "Pronouns: she/her."])
		#expect(detail.links.map(\.title) == ["#swift", "alice.example"])
		#expect(detail.counts == "\(10397.formatted()) posts, 345 following, 231 followers.")
		#expect(detail.dates.hasPrefix("Joined Jan 15, 2025."))
		#expect(detail.dates.hasSuffix("Last posted Dec 15."))
	}

	@Test func aRemoteHandleStaysAsItIs() throws {
		var remote = try account()
		remote.acct = "alice@other.example"
		remote.bot = true
		remote.locked = false
		let detail = ProfileDetail(account: remote, server: "home.example", in: environment())
		#expect(detail.handle == "alice@other.example")
		#expect(detail.notes == ["Bot."])
	}
}

@MainActor
@Suite struct ProfileModelTests {
	private func posts() -> TimelineSource {
		TimelineSource(load: { _ in Page(items: []) }, status: { _ in throw MastodonError.notFound })
	}

	@Test func showsTheKnownCopyThenTheFreshOne() async throws {
		let known = try account()
		var fresh = known
		fresh.followersCount = 500
		let updated = fresh
		let model = ProfileModel(accountID: known.id, account: known, posts: posts(), loadAccount: { _ in updated })
		#expect(model.phase == .loaded)
		await model.load()
		#expect(model.account?.followersCount == 500)
		#expect(model.posts.phase == .loaded)
	}

	@Test func withoutACopyAFailureIsShown() async throws {
		let model = ProfileModel(accountID: "1", account: nil, posts: posts(), loadAccount: { _ in throw MastodonError.offline })
		#expect(model.phase == .loading)
		await model.load()
		guard case .failed = model.phase else {
			Issue.record("expected a failure")
			return
		}
	}

	@Test func withACopyAFailureKeepsIt() async throws {
		let known = try account()
		let model = ProfileModel(accountID: known.id, account: known, posts: posts(), loadAccount: { _ in throw MastodonError.offline })
		await model.load()
		#expect(model.phase == .loaded)
		#expect(model.account == known)
	}
}

@MainActor
@Suite struct AccountListModelTests {
	@Test func loadsPageByPageWithoutRepeats() async throws {
		let alice = try account()
		var bob = alice
		bob.id = "bob"
		let second = bob
		let next = PageCursor<Account>(url: URL(string: "https://home.example/api/v1/statuses/1/reblogged_by?max_id=5")!)
		let model = AccountListModel(
			first: { Page(items: [alice], next: next) },
			page: { _ in Page(items: [alice, second]) }
		)
		await model.loadIfNeeded()
		#expect(model.accounts.map(\.id) == [alice.id])
		#expect(model.hasMore)
		await model.loadMore()
		#expect(model.accounts.map(\.id) == [alice.id, "bob"])
		#expect(!model.hasMore)
	}

	@Test func labelsANameWithItsHandle() throws {
		#expect(AccountListModel.label(for: try account(), settings: .default) == "Alice, user1")
	}
}
