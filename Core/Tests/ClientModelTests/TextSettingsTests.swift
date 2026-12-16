import Foundation
import MastodonAPI
import TestFixtures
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

@MainActor
struct NicknameTests {
	@Test func aNicknameReplacesTheNameEverywhere() throws {
		let status = try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data("status"))
		var settings = TextSettings()
		settings.nicknames = Nicknames.setting("  Mum ", for: status.account, in: [:])
		#expect(settings.nickname(for: status.account) == "Mum")
		#expect(SpokenText.name(of: status.account, settings: settings) == "Mum")
		#expect(PostSummary(status: status, in: TextEnvironment(settings: settings)).name == "Mum")
		#expect(Nicknames.setting(" ", for: status.account, in: settings.nicknames).isEmpty)
	}

	@Test func oldSavedSettingsStillLoad() throws {
		let old = #"{"timeFormat":"absolute","contentWarnings":"textOnly","emojiInNames":"keep","order":"oldestFirst"}"#
		let settings = try JSONDecoder().decode(TextSettings.self, from: Data(old.utf8))
		#expect(settings.timeFormat == .absolute)
		#expect(settings.order == .oldestFirst)
		#expect(settings.nicknames.isEmpty)
		let odd = #"{"timeFormat":"someday","order":"oldestFirst"}"#
		let kept = try JSONDecoder().decode(TextSettings.self, from: Data(odd.utf8))
		#expect(kept.timeFormat == .relative)
		#expect(kept.order == .oldestFirst)
	}
}
