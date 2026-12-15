import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

private final class Calls: @unchecked Sendable {
	private let lock = NSLock()
	private(set) var log: [String] = []
	func add(_ call: String) { lock.withLock { log.append(call) } }
}

@MainActor
@Suite struct RelationshipModelTests {
	private func model(_ start: Relationship, after: Relationship? = nil, calls: Calls = Calls(), locked: Bool = false) throws -> RelationshipModel {
		var account = try MastodonJSON.decoder().decode(Account.self, from: TestFixtures.data("live-verify-credentials"))
		account.id = "7"
		account.displayName = "Bob"
		account.locked = locked
		let answer = after ?? start
		return RelationshipModel(account: account, settings: .default, services: RelationshipModel.Services(
			load: { _ in start },
			follow: { id, reblogs, notify in
				calls.add("follow \(id) reblogs=\(reblogs.map(String.init) ?? "-") notify=\(notify.map(String.init) ?? "-")")
				return answer
			},
			perform: { action, id in
				calls.add("\(action.rawValue) \(id)")
				return answer
			}
		))
	}

	@Test func nothingIsOfferedBeforeItLoads() throws {
		let model = try model(Relationship(id: "7"))
		#expect(model.primary == nil)
		#expect(model.more.isEmpty)
	}

	@Test func aStrangerCanBeFollowedMutedOrBlocked() async throws {
		let model = try model(Relationship(id: "7", following: false, followedBy: true))
		await model.load()
		#expect(model.primary == .follow)
		#expect(model.more == [.mute, .block])
		#expect(model.status == "Follows you.")
		#expect(model.title(.follow) == "Follow")
	}

	@Test func aLockedAccountGetsARequest() async throws {
		let calls = Calls()
		let model = try model(Relationship(id: "7", following: false), after: Relationship(id: "7", following: false, requested: true), calls: calls, locked: true)
		await model.load()
		#expect(model.title(.follow) == "Request to follow")
		#expect(await model.run(.follow).message == "Follow request sent to Bob.")
		#expect(model.primary == .cancelRequest)
		#expect(model.status == "Follow request sent.")
		#expect(calls.log == ["follow 7 reblogs=- notify=-"])
	}

	@Test func followingOffersBoostsAndNotifications() async throws {
		let model = try model(Relationship(id: "7", following: true, showingReblogs: false, notifying: true, muting: true))
		await model.load()
		#expect(model.primary == .unfollow)
		#expect(model.more == [.showBoosts, .stopNotifying, .unmute, .block])
		#expect(model.status == "Boosts hidden. Notifying you of new posts. Muted.")
	}

	@Test func boostsAndNotificationsChangeTheFollow() async throws {
		let calls = Calls()
		let model = try model(Relationship(id: "7", following: true, showingReblogs: true, notifying: false), calls: calls)
		await model.load()
		#expect(await model.run(.hideBoosts).message == "Boosts from Bob are hidden from your home timeline.")
		#expect(await model.run(.notify).message == "You'll be notified when Bob posts.")
		#expect(calls.log == ["follow 7 reblogs=false notify=-", "follow 7 reblogs=- notify=true"])
	}

	@Test func aBlockedAccountOffersUnblock() async throws {
		let calls = Calls()
		let model = try model(Relationship(id: "7", following: false), after: Relationship(id: "7", following: false, blocking: true), calls: calls)
		await model.load()
		#expect(await model.run(.block).message == "Bob blocked.")
		#expect(model.primary == .unblock)
		#expect(model.more == [.mute])
		#expect(calls.log == ["block 7"])
	}

	@Test func aFailureSaysWhyAndKeepsTheState() async throws {
		var account = try MastodonJSON.decoder().decode(Account.self, from: TestFixtures.data("live-verify-credentials"))
		account.displayName = "Bob"
		let model = RelationshipModel(account: account, settings: .default, services: RelationshipModel.Services(
			load: { _ in Relationship(id: "7", following: false) },
			follow: { _, _, _ in throw MastodonError.offline },
			perform: { _, _ in throw MastodonError.offline }
		))
		await model.load()
		let said = await model.run(.follow)
		#expect(said.message == MastodonError.offline.message)
		#expect(!said.succeeded)
		#expect(model.primary == .follow)
	}
}
