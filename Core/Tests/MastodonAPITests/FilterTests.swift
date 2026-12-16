import Foundation
import Testing
@testable import MastodonAPI

struct FilterTests {
	/// The shape someplace.social sends (Mastodon 5.0), with made-up values.
	static let filterJSON = """
	{"id":"12","title":"Spoilers","context":["home","public","thread"],"expires_at":null,"filter_action":"hide",
	 "keywords":[{"id":"30","keyword":"finale","whole_word":true}],"statuses":[]}
	"""

	@Test func decodesAFilter() throws {
		let filter = try MastodonJSON.decoder().decode(Filter.self, from: Data(Self.filterJSON.utf8))
		#expect(filter.title == "Spoilers")
		#expect(filter.context == [.home, .public, .thread])
		#expect(filter.filterAction == .hide)
		#expect(filter.keywords == [FilterKeyword(id: "30", keyword: "finale", wholeWord: true)])
		#expect(filter.expiresAt == nil)
	}

	@Test func decodesMatchesOnAPost() throws {
		var json = try JSONSerialization.jsonObject(with: Fixture.data("status")) as? [String: Any] ?? [:]
		json["filtered"] = [[
			"filter": ["id": "12", "title": "Spoilers", "context": ["home"], "expires_at": "2026-12-20T10:00:00.000Z", "filter_action": "warn"],
			"keyword_matches": ["finale"], "status_matches": NSNull(),
		]]
		let status = try MastodonJSON.decoder().decode(Status.self, from: JSONSerialization.data(withJSONObject: json))
		let result = try #require(status.filtered?.first)
		#expect(result.filter.filterAction == .warn)
		#expect(result.keywordMatches == ["finale"])
		#expect(result.filter.expiresAt != nil)
	}

	@Test func writesNewAndChangedKeywordsAsFormFields() {
		let draft = FilterDraft(
			title: "Spoilers",
			context: [.home, .thread],
			action: .warn,
			expiresIn: nil,
			keywords: [
				.init(id: "30", keyword: "finale", wholeWord: false),
				.init(keyword: "season 3", wholeWord: true),
			],
			removedKeywordIDs: ["31"]
		)
		let fields = draft.fields.map { "\($0.0)=\($0.1)" }
		#expect(fields == [
			"title=Spoilers", "filter_action=warn", "context[]=home", "context[]=thread", "expires_in=",
			"keywords_attributes[0][id]=30", "keywords_attributes[0][keyword]=finale", "keywords_attributes[0][whole_word]=false",
			"keywords_attributes[1][keyword]=season 3", "keywords_attributes[1][whole_word]=true",
			"keywords_attributes[2][id]=31", "keywords_attributes[2][_destroy]=true",
		])
		var keep = draft
		keep.changesExpiry = false
		#expect(!keep.fields.contains { $0.0 == "expires_in" })
	}
}
