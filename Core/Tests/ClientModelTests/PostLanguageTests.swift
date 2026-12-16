import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

struct PostLanguageTests {
	@Test func picksTheLanguageOnlyWhenItDiffers() {
		#expect(PostLanguageReading.off.language(of: "de", device: "en") == nil)
		#expect(PostLanguageReading.text.language(of: "de", device: "en") == "de")
		#expect(PostLanguageReading.whole.language(of: "en", device: "en") == nil)
		#expect(PostLanguageReading.whole.language(of: "pt-BR", device: "pt") == nil)
		#expect(PostLanguageReading.text.language(of: nil, device: "en") == nil)
		#expect(PostLanguageReading.text.language(of: "", device: "en") == nil)
	}

	@Test func splitsMarkedLabels() {
		let label = "Alice: \(PostLanguageMarks.mark("Guten Morgen.", if: true)) 4 minutes ago"
		let segments = PostLanguageMarks.segments(label)
		#expect(segments.map(\.text) == ["Alice: ", "Guten Morgen.", " 4 minutes ago"])
		#expect(segments.map(\.isPost) == [false, true, false])
		#expect(PostLanguageMarks.strip(label) == "Alice: Guten Morgen. 4 minutes ago")
		#expect(PostLanguageMarks.mark("", if: true) == "")
		#expect(PostLanguageMarks.mark("x", if: false) == "x")
	}

	@Test func marksThePostTextThroughATemplate() throws {
		let status = try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data("status"))
		let now = Date(timeIntervalSince1970: 1_797_324_000)
		var settings = TextSettings.default
		settings.marksPostText = true
		let label = PostTemplates.default.label(for: status, in: TextEnvironment(settings: settings, now: now))
		let post = PostLanguageMarks.segments(label).filter(\.isPost)
		#expect(!post.isEmpty)
		let plain = PostTemplates.default.label(for: status, in: TextEnvironment(now: now))
		#expect(PostLanguageMarks.strip(label) == plain)
	}

	@Test func theMarkingFlagIsNotSaved() throws {
		var settings = TextSettings.default
		settings.marksPostText = true
		let data = try JSONEncoder().encode(settings)
		#expect(try JSONDecoder().decode(TextSettings.self, from: data) == .default)
	}
}
