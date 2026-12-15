import Foundation
import MastodonAPI
import Testing
import TestFixtures
@testable import ClientModel

private final class Calls: @unchecked Sendable {
	private let lock = NSLock()
	private var list: [String] = []
	var all: [String] { lock.withLock { list } }
	func add(_ call: String) { lock.withLock { list.append(call) } }
}

@MainActor
@Suite struct InteractionsTests {
	private func post(favourited: Bool = false, favourites: Int = 2) throws -> Status {
		var status = try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data("status"))
		status.reblog = nil
		status.favourited = favourited
		status.reblogged = false
		status.bookmarked = false
		status.favouritesCount = favourites
		return status
	}

	@Test func favouritingShowsAtOnceAndCounts() async throws {
		let calls = Calls()
		let status = try post()
		let interactions = Interactions { action, id in
			calls.add("\(action.rawValue) \(id)")
			return status
		}
		let said = await interactions.toggle(.favourite, on: status)
		#expect(said == "Favourited.")
		#expect(interactions.confirmedCount == 1)
		#expect(calls.all == ["favourite \(status.id)"])
		#expect(interactions.isOn(.favourite, for: status))
		#expect(interactions.applied(to: status).favouritesCount == 3)
		#expect(interactions.applied(to: status).favourited == true)

		#expect(await interactions.toggle(.favourite, on: status) == "Favourite removed.")
		#expect(calls.all.last == "unfavourite \(status.id)")
		#expect(interactions.applied(to: status).favouritesCount == 2)
	}

	@Test func aRefusalUndoesTheChange() async throws {
		let status = try post()
		let interactions = Interactions { _, _ in throw MastodonError.notFound }
		let said = await interactions.toggle(.boost, on: status)
		#expect(said == "Couldn't boost this post. \(MastodonError.notFound.message)")
		#expect(!interactions.isOn(.boost, for: status))
		#expect(interactions.confirmedCount == 0)
	}

	@Test func aBoostActsOnThePostItShows() async throws {
		let calls = Calls()
		let inner = try post(favourited: true, favourites: 5)
		var boost = try post()
		boost.id = "boost"
		boost.reblog = Indirect(inner)
		let interactions = Interactions { action, id in
			calls.add("\(action.rawValue) \(id)")
			return inner
		}
		#expect(interactions.isOn(.favourite, for: boost))
		await interactions.toggle(.favourite, on: boost)
		#expect(calls.all == ["unfavourite \(inner.id)"])
		// The same post, met directly, reads the same.
		#expect(!interactions.isOn(.favourite, for: inner))
		#expect(interactions.applied(to: boost).displayed.favouritesCount == 4)
	}

	@Test func namesTheActionByWhatItWillDo() {
		#expect(Interaction.favourite.actionName(isOn: false) == "Favourite")
		#expect(Interaction.boost.actionName(isOn: true) == "Remove boost")
	}
}
