import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

private let posted = Date(timeIntervalSince1970: 1_797_323_878)

private func status(_ name: String) throws -> Status {
	try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data(name))
}

@Suite struct PeopleTests {
	@Test func aPostsPeopleAreTheAuthorBoosterAndMentions() throws {
		let choices = PersonChoice.people(in: try status("status"), settings: .default)
		#expect(choices.map(\.label) == ["Alice, author", "bob@other.example, mentioned"])
		#expect(choices.last?.target.id == "2002")
	}

	@Test func aBoostAddsTheBooster() throws {
		let choices = PersonChoice.people(in: try status("status-boost-of-quote"), settings: .default)
		#expect(choices.count >= 2)
		#expect(choices[1].label.hasSuffix(", boosted it"))
	}

	@Test func theDefaultPictureIsNoPicture() throws {
		var account = try status("status").account
		account.avatarStatic = URL(string: "https://example.social/avatars/original/missing.png")
		account.avatar = account.avatarStatic
		#expect(account.pictureURL == nil)
		account.avatarStatic = URL(string: "https://files.example.social/accounts/avatars/1.png")
		#expect(account.pictureURL != nil)
	}

	@Test func paragraphsKeepTheirLinks() {
		let text = PostText(html: "<p>See <a href=\"https://a.example\">a.example</a>.</p><p>And <a href=\"https://b.example\">b.example</a>.</p>")
		let paragraphs = text.paragraphs
		#expect(paragraphs.map(\.text) == ["See a.example.", "And b.example."])
		#expect(paragraphs.map { $0.links.map(\.title) } == [["a.example"], ["b.example"]])
		if let link = paragraphs.last?.links.first {
			#expect(paragraphs[1].text[link.range] == "b.example")
		}
	}
}

@Suite struct OriginPostTests {
	private let home = URL(string: "https://someplace.social")!

	@Test func findsAMastodonPostOnItsServer() throws {
		let origin = try #require(OriginPost(uri: "https://mastodon.social/users/alice/statuses/1234", localServer: home))
		#expect(origin.server.absoluteString == "https://mastodon.social")
		#expect(origin.id == "1234")
	}

	@Test func ignoresLocalAndOtherSoftwaresPosts() {
		#expect(OriginPost(uri: "https://someplace.social/users/me/statuses/1", localServer: home) == nil)
		#expect(OriginPost(uri: "https://pleroma.example/objects/0b5e-uuid", localServer: home) == nil)
		#expect(OriginPost(uri: "https://misskey.example/notes/9abc", localServer: home) == nil)
		#expect(OriginPost(uri: "http://plain.example/users/a/statuses/1", localServer: home) == nil)
	}
}

@Suite struct PostSummaryTests {
	private func environment(minutes: Double) -> TextEnvironment {
		TextEnvironment(now: posted.addingTimeInterval(minutes * 60), locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC") ?? .current)
	}

	@Test func summarisesForTheRow() throws {
		let summary = PostSummary(status: try status("status"), in: environment(minutes: 4))
		#expect(summary.name == "Alice")
		#expect(summary.handle == "@alice")
		#expect(summary.time == "4m")
		#expect(summary.replyTo == "Replying to @bob")
		#expect(summary.contentWarning == "Flashing lights")
		#expect(summary.textHidden)
		#expect(summary.attachments == "Video")
		#expect(summary.hasPoll)
		#expect(summary.replies == 2)
		#expect(summary.boosts == 5)
		#expect(summary.favourites == 11)
		#expect(summary.initial == "A")
	}

	@Test func listsEachLinkOnce() throws {
		var post = try status("status")
		post.content = #"<p><a href="https://example.social/tags/swift" class="mention hashtag">#<span>swift</span></a> and <a href="https://example.social/tags/swift" class="mention hashtag">#<span>Swift</span></a>, see <a href="https://example.com/page">example.com/page</a></p>"#
		let summary = PostSummary(status: post, in: environment(minutes: 4))
		#expect(summary.links.map(\.title) == ["#swift", "example.com/page"])
	}

	@Test func theLinkToAQuotedPostStaysAmongTheLinks() throws {
		// The boosted post quotes another one, which is shown separately:
		// the text drops the "RE:" line, the links keep it.
		var post = try status("status-boost-of-quote").displayed
		post.content = #"<p class="quote-inline">RE: <a href="https://e.example/@a/1">e.example/@a/1</a></p><p>My take.</p>"#
		let summary = PostSummary(status: post, in: environment(minutes: 4))
		#expect(summary.text == "My take.")
		#expect(summary.links.map(\.title) == ["e.example/@a/1"])
	}

	@Test func shortTimes() {
		#expect(PostSummary.shortTime(posted, in: environment(minutes: 0.5)) == "now")
		#expect(PostSummary.shortTime(posted, in: environment(minutes: 125)) == "2h")
		#expect(PostSummary.shortTime(posted, in: environment(minutes: 3 * 1440)) == "3d")
		#expect(PostSummary.shortTime(posted, in: environment(minutes: 10 * 1440)) == "Dec 15")
	}
}
