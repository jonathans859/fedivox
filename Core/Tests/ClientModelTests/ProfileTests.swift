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
		#expect(detail.notes == ["This account requires follow approval."])
		#expect(detail.bio.map(\.text) == ["Hello, I like #swift.", "Second paragraph."])
		#expect(detail.bio.first?.links.map(\.title) == ["#swift"])
		#expect(detail.fields.map(\.spoken) == ["Website: alice.example, verified.", "Pronouns: she/her."])
		#expect(detail.fields.first?.url?.absoluteString == "https://alice.example")
		#expect(detail.fields.first?.verified == true)
		#expect(detail.fields.last?.url == nil)
		#expect(detail.posts == 10397)
		#expect(detail.following == 345)
		#expect(detail.followers == 231)
		#expect(detail.joined == "Joined Jan 15, 2025.")
		#expect(detail.lastPost == "Last post Dec 15.")
		#expect(detail.initial == "A")
	}

	@Test func aRemoteHandleStaysAsItIs() throws {
		var remote = try account()
		remote.acct = "alice@other.example"
		remote.bot = true
		remote.locked = false
		let detail = ProfileDetail(account: remote, server: "home.example", in: environment())
		#expect(detail.handle == "alice@other.example")
		#expect(detail.notes == ["This account is a bot."])
	}
}

@MainActor
@Suite struct ProfileModelTests {
	private func services(
		account: @escaping @Sendable (String) async throws -> Account,
		resolve: @escaping @Sendable (String) async throws -> Account = { _ in throw MastodonError.notFound }
	) -> ProfileModel.Services {
		ProfileModel.Services(
			account: account,
			resolve: resolve,
			featuredTags: { _ in [] },
			posts: { _, _ in TimelineSource(load: { _ in Page(items: []) }, status: { _ in throw MastodonError.notFound }) }
		)
	}

	@Test func showsTheKnownCopyThenTheFreshOne() async throws {
		let known = try account()
		var fresh = known
		fresh.followersCount = 500
		let updated = fresh
		let model = ProfileModel(target: .local(known), services: services(account: { _ in updated }))
		#expect(model.phase == .loaded)
		await model.load()
		#expect(model.account?.followersCount == 500)
		#expect(model.posts?.phase == .loaded)
	}

	@Test func withoutACopyAFailureIsShown() async throws {
		let target = ProfileTarget(id: "1", acct: "alice", account: nil)
		let model = ProfileModel(target: target, services: services(account: { _ in throw MastodonError.offline }))
		#expect(model.phase == .loading)
		await model.load()
		guard case .failed = model.phase else {
			Issue.record("expected a failure")
			return
		}
	}

	@Test func withACopyAFailureKeepsIt() async throws {
		let known = try account()
		let model = ProfileModel(target: .local(known), services: services(account: { _ in throw MastodonError.offline }))
		await model.load()
		#expect(model.phase == .loaded)
		#expect(model.account == known)
		#expect(model.posts == nil)
		#expect(model.postsProblem != nil)
	}

	@Test func anotherServersAccountIsFoundByHandle() async throws {
		var remote = try account()
		remote.id = "999"
		var local = remote
		local.id = "42"
		let found = local
		let target = ProfileTarget.remote(remote, server: "other.example")
		#expect(target.acct == "user1@other.example")
		#expect(target.id == nil)
		let model = ProfileModel(target: target, services: services(
			account: { _ in throw MastodonError.notFound },
			resolve: { acct in
				#expect(acct == "user1@other.example")
				return found
			}
		))
		await model.load()
		#expect(model.account?.id == "42")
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
			first: { AccountListModel.FirstPage(page: Page(items: [alice], next: next), server: nil) },
			page: { _ in Page(items: [alice, second]) }
		)
		await model.loadIfNeeded()
		#expect(model.accounts.map(\.id) == [alice.id])
		#expect(model.hasMore)
		await model.loadMore()
		#expect(model.accounts.map(\.id) == [alice.id, "bob"])
		#expect(!model.hasMore)
	}

	@Test func anotherServersListOpensProfilesByHandle() async throws {
		let alice = try account()
		let model = AccountListModel(
			first: { AccountListModel.FirstPage(page: Page(items: [alice]), server: "other.example") },
			page: { _ in Page(items: []) }
		)
		await model.loadIfNeeded()
		let target = model.target(for: alice)
		#expect(target.id == nil)
		#expect(target.acct == "user1@other.example")
		#expect(model.label(for: alice, settings: .default) == "Alice, user1@other.example")
	}

	@Test func anEmptyListSaysWhy() {
		#expect(AccountListModel.emptyMessage(.boosts, count: 0) == "No one has boosted this post yet.")
		#expect(AccountListModel.emptyMessage(.favourites, count: 3) == "Your server can't see who favourited this post.")
	}

	@Test func labelsANameWithItsHandle() throws {
		let model = AccountListModel(first: { AccountListModel.FirstPage(page: Page(items: []), server: nil) }, page: { _ in Page(items: []) })
		#expect(model.label(for: try account(), settings: .default) == "Alice, user1")
	}
}

@Suite struct ProfilePictureLabelTests {
	@Test func readsTheOwnersDescription() {
		#expect(ProfileDetail.label("Profile picture", description: "A cat in a hat") == "Profile picture: A cat in a hat.")
		#expect(ProfileDetail.label("Header picture", description: " A beach! ") == "Header picture: A beach!")
	}

	@Test func saysWhenThereIsNone() {
		#expect(ProfileDetail.label("Profile picture", description: nil) == "Profile picture, no description.")
		#expect(ProfileDetail.label("Header picture", description: "  ") == "Header picture, no description.")
	}
}

