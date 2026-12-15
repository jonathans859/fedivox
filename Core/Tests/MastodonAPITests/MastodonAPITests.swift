import Testing
@testable import MastodonAPI

@Test func v1PrefixIsAnAbsolutePath() {
	#expect(MastodonAPI.v1Prefix.hasPrefix("/"))
	#expect(!MastodonAPI.v1Prefix.hasSuffix("/"))
}
