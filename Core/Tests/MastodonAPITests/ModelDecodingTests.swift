import Foundation
import Testing
@testable import MastodonAPI

@Suite struct DateDecodingTests {
	@Test(arguments: [
		"2026-12-15T08:37:58.000Z",
		"2026-12-15T08:37:58Z",
		"2026-12-15T09:37:58.000+01:00",
	])
	func timestampsDecodeToTheSameInstant(text: String) throws {
		let date = try #require(MastodonJSON.parseDate(text))
		#expect(date == Date(timeIntervalSince1970: 1_797_323_878))
	}

	@Test func aBareDayDecodesToMidnightUTC() throws {
		let date = try #require(MastodonJSON.parseDate("2026-12-15"))
		#expect(date == Date(timeIntervalSince1970: 1_797_292_800))
	}

	@Test func nonsenseDoesNotDecode() {
		#expect(MastodonJSON.parseDate("yesterday") == nil)
	}
}

@Suite struct StatusDecodingTests {
	@Test func decodesEveryPartOfAFullPost() throws {
		let status = try Fixture.decode(Status.self, from: "status")
		#expect(status.id == "117789401372585919")
		#expect(status.visibility == .public)
		#expect(status.sensitive)
		#expect(status.spoilerText == "Flashing lights")
		#expect(status.editedAt != nil)
		#expect(status.inReplyToID == "117789400000000000")
		#expect(status.inReplyToAccountID == "2002")
		#expect(status.quotesCount == 1)
		#expect(status.reblogged == true)

		let video = try #require(status.mediaAttachments.first)
		#expect(video.type == .video)
		#expect(video.description == "A screen reader user scrolls through a timeline.")
		#expect(video.meta?.original?.duration == 83.648)
		#expect(video.remoteURL == nil)

		#expect(status.mentions.map(\.acct) == ["bob@other.example"])
		#expect(status.tags.map(\.name) == ["accessibility"])
		#expect(status.emojis.first?.staticURL?.absoluteString == "https://files.example.social/emoji/wave.png")

		let poll = try #require(status.poll)
		#expect(poll.options.map(\.title) == ["Yes", "No"])
		#expect(poll.ownVotes == [0])

		let card = try #require(status.card)
		#expect(card.type == .video)
		#expect(card.title == "Timeline tour")
	}

	@Test func decodesTheAccount() throws {
		let account = try Fixture.decode(Status.self, from: "status").account
		#expect(account.acct == "alice")
		#expect(account.displayName == "Alice :wave:")
		#expect(account.lastStatusAt == MastodonJSON.parseDate("2026-12-15"))
		#expect(account.fields.first?.verifiedAt != nil)
		#expect(account.moved == nil)
	}

	@Test func aBoostOfAQuoteKeepsAllThreeLevels() throws {
		let boost = try Fixture.decode(Status.self, from: "status-boost-of-quote")
		#expect(boost.content.isEmpty)

		let quoting = try #require(boost.reblog?.value)
		#expect(boost.displayed == quoting)
		#expect(quoting.visibility == .unlisted)
		#expect(quoting.quote?.state == .accepted)

		let quoted = try #require(quoting.quote?.quotedStatus?.value)
		#expect(quoted.account.acct == "carol@third.example")
		// A quote inside a quoted post is only referenced by id.
		#expect(quoted.quote?.quotedStatus == nil)
		#expect(quoted.quote?.quotedStatusID == "116000000000000009")
	}

	@Test func anEmptyAvatarURLBecomesNilInsteadOfFailing() throws {
		let bob = try #require(Fixture.decode(Status.self, from: "status-boost-of-quote").reblog?.value.account)
		#expect(bob.avatar == nil)
		#expect(bob.header != nil)
	}

	@Test func unknownVisibilityIsKept() throws {
		let json = try String(decoding: Fixture.data("status"), as: UTF8.self)
			.replacingOccurrences(of: #""visibility": "public""#, with: #""visibility": "local""#)
		let status = try MastodonJSON.decoder().decode(Status.self, from: Data(json.utf8))
		#expect(status.visibility.rawValue == "local")
	}

	@Test func survivesAnEncodeDecodeRoundTrip() throws {
		let status = try Fixture.decode(Status.self, from: "status-boost-of-quote")
		let data = try MastodonJSON.encoder().encode(status)
		let again = try MastodonJSON.decoder().decode(Status.self, from: data)
		#expect(again == status)
	}
}

@Suite struct NotificationDecodingTests {
	@Test func decodesKnownAndUnknownKinds() throws {
		let notifications = try Fixture.decode([MastodonNotification].self, from: "notifications")
		#expect(notifications.map(\.type) == [.mention, .follow, MastodonNotification.Kind(rawValue: "annual_report")])
		#expect(notifications[0].status?.visibility == .direct)
		#expect(notifications[1].status == nil)
		#expect(notifications[2].groupKey == nil)
	}
}

@Suite struct InstanceDecodingTests {
	@Test func decodesAMastodonServer() throws {
		let instance = try Fixture.decode(Instance.self, from: "instance")
		#expect(instance.domain == "example.social")
		#expect(instance.apiVersions?.mastodon == 12)
		#expect(instance.configuration?.statuses?.maxCharacters == 500)
		#expect(instance.configuration?.statuses?.charactersReservedPerURL == 23)
		#expect(instance.configuration?.mediaAttachments?.descriptionLimit == 10000)
		#expect(instance.configuration?.polls?.maxOptions == 4)
		#expect(instance.rules?.first?.text == "Be kind.")
		#expect(instance.usage?.users?.activeMonth == 7068)
	}

	@Test func decodesAServerThatSendsAlmostNothing() throws {
		let instance = try Fixture.decode(Instance.self, from: "instance-minimal")
		#expect(instance.configuration?.statuses?.maxCharacters == 5000)
		#expect(instance.apiVersions == nil)
		#expect(instance.rules == nil)
	}
}
