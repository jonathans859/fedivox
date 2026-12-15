import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@Suite struct PostTextTests {
	@Test func paragraphsAndLineBreaks() {
		let text = PostText(html: "<p>First line<br>second line</p><p>New paragraph</p>").text
		#expect(text == "First line\nsecond line\n\nNew paragraph")
	}

	@Test func whitespaceCollapsesLikeHTML() {
		let text = PostText(html: "<p>  lots   of\n\tspace  </p>\n<p> here </p>").text
		#expect(text == "lots of space\n\nhere")
	}

	@Test func entitiesAreDecoded() {
		let text = PostText(html: "<p>Tom &amp; Jerry&#39;s &lt;3 &#x1F600; &unknown; a&b</p>").text
		#expect(text == "Tom & Jerry's <3 😀 &unknown; a&b")
	}

	@Test func longLinksReadAsTheirVisiblePart() throws {
		let html = #"<p>See <a href="https://example.com/a/very/long/path/here" rel="nofollow noopener" target="_blank"><span class="invisible">https://</span><span class="ellipsis">example.com/a/very/lo</span><span class="invisible">ng/path/here</span></a> now</p>"#
		let post = PostText(html: html)
		#expect(post.text == "See example.com/a/very/lo… now")
		let link = try #require(post.links.first)
		#expect(link.kind == .web)
		#expect(link.title == "example.com/a/very/lo…")
		#expect(link.url?.absoluteString == "https://example.com/a/very/long/path/here")
	}

	@Test func fullURLsAsLinkTextLoseTheirScheme() {
		let post = PostText(html: #"<p>Read <a href="https://news.example/story">https://news.example/story</a>.</p>"#)
		#expect(post.text == "Read news.example/story.")
		#expect(post.links.first?.title == "news.example/story")
		#expect(post.links.first?.url?.absoluteString == "https://news.example/story")
	}

	@Test func aBareSchemeStaysAsWritten() {
		#expect(PostText(html: #"<a href="https://x.example">https://</a>"#).text == "https://")
	}

	@Test func shortLinksWithoutEllipsis() {
		let html = #"<p><a href="https://example.com/"><span class="invisible">https://</span><span class="">example.com/</span><span class="invisible"></span></a></p>"#
		#expect(PostText(html: html).text == "example.com/")
	}

	@Test func mentionsResolveToTheMentionedAccount() throws {
		let html = #"<p><span class="h-card" translate="no"><a href="https://other.example/@bob" class="u-url mention">@<span>bob</span></a></span> hi</p>"#
		let mention = try MastodonJSON.decoder().decode(Mention.self, from: Data(#"{"id":"2","username":"bob","acct":"bob@other.example","url":"https://other.example/@bob"}"#.utf8))
		let post = PostText(html: html, mentions: [mention])
		#expect(post.text == "@bob hi")
		#expect(post.links.first?.kind == .mention(acct: "bob@other.example"))
		#expect(post.links.first?.title == "@bob")
	}

	@Test func anUnknownMentionFallsBackToItsText() {
		let html = #"<p><a href="https://x.example/@carol" class="u-url mention">@<span>carol</span></a></p>"#
		#expect(PostText(html: html).links.first?.kind == .mention(acct: "carol"))
	}

	@Test func hashtags() {
		let html = #"<p>I love <a href="https://example.social/tags/swift" class="mention hashtag" rel="tag">#<span>Swift</span></a>!</p>"#
		let post = PostText(html: html)
		#expect(post.text == "I love #Swift!")
		#expect(post.links.first?.kind == .hashtag(name: "Swift"))
	}

	@Test func linkRangesPointAtTheirText() {
		let html = #"<p>Hi <a href="https://a.example/@x" class="u-url mention">@<span>x</span></a>, see <a href="https://b.example/">b.example</a><br>and <a href="https://example.social/tags/t" class="mention hashtag">#<span>t</span></a></p>"#
		let post = PostText(html: html)
		#expect(post.text == "Hi @x, see b.example\nand #t")
		#expect(post.links.map { String(post.text[$0.range]) } == ["@x", "b.example", "#t"])
	}

	@Test func aLinkRightAfterAParagraphStartsAfterTheBreak() {
		let post = PostText(html: #"<p>One</p><p><a href="https://e.example/">e.example</a></p>"#)
		#expect(post.links.map { String(post.text[$0.range]) } == ["e.example"])
	}

	@Test func quoteFallbackIsHiddenOnlyWhenAsked() {
		let html = #"<p class="quote-inline">RE: <a href="https://e.example/@a/1">e.example/@a/1</a></p><p>My take.</p>"#
		#expect(PostText(html: html).text == "RE: e.example/@a/1\n\nMy take.")
		let hidden = PostText(html: html, hidingQuoteFallback: true)
		#expect(hidden.text == "My take.")
		#expect(hidden.links.isEmpty)
	}

	@Test func listsGetMarkers() {
		let html = "<p>Steps:</p><ol><li>Open</li><li>Read</li></ol><ul><li>Bullet</li></ul><p>Done</p>"
		#expect(PostText(html: html).text == "Steps:\n\n1. Open\n2. Read\n\n• Bullet\n\nDone")
	}

	@Test func blockquotesAndCode() {
		let html = "<blockquote><p>Quoted</p></blockquote><pre><code>let x = 1\n    let y = 2</code></pre><p>After <strong>bold</strong> and <em>it</em></p>"
		#expect(PostText(html: html).text == "Quoted\n\nlet x = 1\n    let y = 2\n\nAfter bold and it")
	}

	@Test func brokenHTMLNeverFails() {
		#expect(PostText(html: "a < b and c > d").text == "a < b and c > d")
		#expect(PostText(html: "<p>unclosed <a href=\"x\">link").text == "unclosed link")
		#expect(PostText(html: "<p>comment<!-- hidden --> after</p>").text == "comment after")
		#expect(PostText(html: "</p></span>stray ends").text == "stray ends")
		#expect(PostText(html: "<").text == "<")
		#expect(PostText(html: "").text == "")
	}

	@Test func scriptsAreSkipped() {
		#expect(PostText(html: "<p>Hi<script>alert(1)</script></p>").text == "Hi")
	}

	@Test func plainTextStaysAsItIs() {
		#expect(PostText(html: "Just text, no tags.").text == "Just text, no tags.")
	}
}

/// Every post in the captured timeline, notifications and thread.
@Suite struct PostTextRealDataTests {
	private func allStatuses() throws -> [Status] {
		let decoder = MastodonJSON.decoder()
		let home = try decoder.decode([Status].self, from: TestFixtures.data("live-home"))
		let notes = try decoder.decode([MastodonNotification].self, from: TestFixtures.data("live-notifications"))
		let context = try decoder.decode(StatusContext.self, from: TestFixtures.data("live-context"))
		let posts = home + notes.compactMap(\.status) + context.ancestors + context.descendants
		return posts.flatMap { status in [status] + (status.reblog.map { [$0.value] } ?? []) }
	}

	@Test func noRealPostKeepsMarkupOrHiddenURLParts() throws {
		let statuses = try allStatuses()
		#expect(statuses.count > 80)
		for status in statuses where !status.content.isEmpty {
			let text = PostText(html: status.content, mentions: status.mentions).text
			#expect(!text.contains("<p"), "\(status.id)")
			#expect(!text.contains("<br"), "\(status.id)")
			#expect(!text.contains("&amp;"), "\(status.id)")
			#expect(!text.contains("&#39;"), "\(status.id)")
			// The anonymized fixtures turn "https://" into a lorem word plus "://".
			#expect(!text.contains("://"), "\(status.id)")
			#expect(!text.hasPrefix("\n") && !text.hasSuffix("\n"), "\(status.id)")
			#expect(!text.contains("\n\n\n"), "\(status.id)")
			#expect(!text.contains("  "), "\(status.id)")
		}
	}

	@Test func everyRealLinkIsFoundAndRangesMatchTitles() throws {
		for status in try allStatuses() where !status.content.isEmpty {
			let post = PostText(html: status.content, mentions: status.mentions)
			let anchors = status.content.components(separatedBy: "<a ").count - 1
			#expect(post.links.count == anchors, "\(status.id)")
			for link in post.links {
				#expect(String(post.text[link.range]) == link.title, "\(status.id)")
			}
			let mentioned = post.links.compactMap { link -> String? in
				if case .mention(let acct) = link.kind { return acct }
				return nil
			}
			// Every resolved mention is one of the post's own mentions.
			for acct in mentioned where status.mentions.contains(where: { $0.acct == acct }) == false {
				#expect(!acct.contains("@") || acct.isEmpty, "\(status.id): \(acct)")
			}
		}
	}
}
