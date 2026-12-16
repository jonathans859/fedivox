import Foundation
import Testing
@testable import ClientModel

@Suite struct TextSettingsTests {
	@Test func defaultsFavourFewerWords() {
		let settings = TextSettings.default
		#expect(settings.timeFormat == .relative)
		#expect(settings.contentWarnings == .warningOnly)
		#expect(settings.emojiInNames == .remove)
		#expect(settings.order == .newestFirst)
	}

	@Test func rawValuesAreStableStorageKeys() throws {
		let json = try JSONEncoder().encode(TextSettings(timeFormat: .absolute, contentWarnings: .textOnly, emojiInNames: .readAsWords, order: .oldestFirst))
		let text = String(decoding: json, as: UTF8.self)
		for key in ["\"absolute\"", "\"textOnly\"", "\"readAsWords\"", "\"oldestFirst\""] {
			#expect(text.contains(key))
		}
		#expect(try JSONDecoder().decode(TextSettings.self, from: json).order == .oldestFirst)
	}
}

struct ReadingLanguageTests {
	@Test func switchesOnlyForOtherLanguages() {
		#expect(readingLanguage(of: "de", device: "en") == "de")
		#expect(readingLanguage(of: "en", device: "en") == nil)
		#expect(readingLanguage(of: "pt-BR", device: "pt") == nil)
		#expect(readingLanguage(of: nil, device: "en") == nil)
		#expect(readingLanguage(of: "", device: "en") == nil)
	}
}
