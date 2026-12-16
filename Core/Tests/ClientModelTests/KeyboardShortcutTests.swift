import Foundation
import Testing
@testable import ClientModel

struct KeyboardShortcutTests {
	@Test func speaksAndShowsChordsTheAppleWay() {
		let chord = KeyChord("F", [.command, .shift])
		#expect(chord.spoken == "Shift-Command-F")
		#expect(chord.symbols == "⇧⌘F")
		#expect(KeyChord("return", .option).spoken == "Option-Return")
		#expect(KeyChord("/", .command).spoken == "Command-Slash")
		#expect(KeyChord("/", .command).symbols == "⌘/")
	}

	@Test func refusesChordsThatCantWork() {
		#expect(KeyChord("r").problem != nil)
		#expect(KeyChord("r", .shift).problem != nil)
		#expect(KeyChord("return", .shift).problem == nil)
		#expect(KeyChord("k", [.control, .option]).problem?.contains("VoiceOver") == true)
		#expect(KeyChord("c", .command).problem == "Command-C is taken by the system for Copy.")
		#expect(ShortcutMap().problem(with: KeyChord("2", .command)) == "Command-2 is kept for switching tabs.")
		#expect(ShortcutMap().problem(with: KeyChord("r", .command)) == nil)
	}

	@Test func defaultsAreUsableAndDistinct() {
		let chords = ShortcutAction.allCases.compactMap(\.defaultChord)
		#expect(Set(chords).count == chords.count)
		for chord in chords {
			#expect(ShortcutMap().problem(with: chord) == nil, "\(chord.spoken)")
		}
	}

	@Test func assigningMovesAChordFromItsOwner() {
		var map = ShortcutMap()
		let taken = map.assign(KeyChord("r", .command), to: .boost)
		#expect(taken == .reply)
		#expect(map.chord(for: .reply) == nil)
		#expect(map.action(for: KeyChord("r", .command)) == .boost)
		// Resetting Reply takes its chord back from Boost.
		#expect(map.reset(.reply) == .boost)
		#expect(map.chord(for: .boost) == nil)
		#expect(map.reset(.boost) == nil)
		#expect(map == ShortcutMap.default)
	}

	@MainActor
	@Test func clearedShortcutsSurviveARestart() throws {
		let defaults = try #require(UserDefaults(suiteName: "KeyboardShortcutTests"))
		defaults.removePersistentDomain(forName: "KeyboardShortcutTests")
		let settings = AppSettings(defaults: defaults)
		settings.shortcuts.clear(.reply)
		settings.shortcuts.assign(KeyChord("j", [.option, .command]), to: .favourite)
		let again = AppSettings(defaults: defaults)
		#expect(again.shortcuts.chord(for: .reply) == nil)
		#expect(again.shortcuts.chord(for: .favourite) == KeyChord("j", [.option, .command]))
		#expect(again.shortcuts.chord(for: .boost) == ShortcutAction.boost.defaultChord)
	}
}
