import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
@Suite struct PollVoteTests {
	private nonisolated static func pollJSON() -> [String: Any] { [
		"id": "77", "expires_at": NSNull(), "expired": false, "multiple": false,
		"votes_count": 3, "voters_count": 3, "emojis": [], "voted": false, "own_votes": [],
		"options": [["title": "Yes", "votes_count": 2], ["title": "No", "votes_count": 1]],
	] }

	private func status(boosted: Bool = false) throws -> Status {
		var json = try JSONSerialization.jsonObject(with: TestFixtures.data("status")) as? [String: Any] ?? [:]
		json["poll"] = Self.pollJSON()
		if boosted {
			var boost = json
			boost["id"] = "boost-1"
			boost["poll"] = NSNull()
			boost["reblog"] = json
			json = boost
		}
		return try MastodonJSON.decoder().decode(Status.self, from: JSONSerialization.data(withJSONObject: json))
	}

	private func model(_ status: Status, fails: Bool = false) -> PostDetailModel {
		PostDetailModel(
			status: status,
			loadContext: { _ in throw MastodonError.notFound },
			loadStatus: { _ in throw MastodonError.notFound },
			vote: { id, choices in
				if fails { throw MastodonError.unprocessable(serverMessage: "You have already voted on this poll") }
				var poll = Self.pollJSON()
				poll["voted"] = true
				poll["own_votes"] = choices
				poll["votes_count"] = 4
				poll["options"] = [["title": "Yes", "votes_count": 2], ["title": "No", "votes_count": 2]]
				#expect(id == "77")
				return try MastodonJSON.decoder().decode(Poll.self, from: JSONSerialization.data(withJSONObject: poll))
			}
		)
	}

	@Test func votesAndShowsTheResults() async throws {
		let model = model(try status())
		#expect(model.canVote)
		#expect(await model.vote([1]) == nil)
		#expect(!model.canVote)
		#expect(model.status.poll?.ownVotes == [1])
		#expect(model.detail(settings: .default).poll?.options[1].isOwnVote == true)
	}

	@Test func votesInABoostedPoll() async throws {
		let model = model(try status(boosted: true))
		#expect(model.canVote)
		#expect(await model.vote([0]) == nil)
		#expect(model.status.displayed.poll?.voted == true)
	}

	@Test func aRefusedVoteSaysWhy() async throws {
		let model = model(try status(), fails: true)
		let message = await model.vote([0])
		#expect(message?.hasPrefix("Your vote didn't count.") == true)
		#expect(model.canVote)
		#expect(await model.vote([]) == "Choose an option first.")
	}
}
