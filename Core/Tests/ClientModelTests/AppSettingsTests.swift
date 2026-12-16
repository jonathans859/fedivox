import Foundation
import Testing
@testable import ClientModel

@MainActor
@Suite(.serialized) struct AppSettingsTests {
	private func freshDefaults() throws -> UserDefaults {
		let defaults = try #require(UserDefaults(suiteName: "AppSettingsTests"))
		defaults.removePersistentDomain(forName: "AppSettingsTests")
		return defaults
	}

	@Test func opensTheThreadUnlessChanged() throws {
		#expect(AppSettings(defaults: try freshDefaults()).postActivation == .thread)
	}

	@Test func keepsAChoiceAcrossLaunches() throws {
		let defaults = try freshDefaults()
		AppSettings(defaults: defaults).postActivation = .details
		#expect(AppSettings(defaults: defaults).postActivation == .details)
	}

	@Test func ignoresAnUnknownStoredValue() throws {
		let defaults = try freshDefaults()
		defaults.set("sideways", forKey: AppSettings.Keys.postActivation)
		#expect(AppSettings(defaults: defaults).postActivation == .thread)
	}

	@Test func linksAreActionsUntilTurnedOff() throws {
		let defaults = try freshDefaults()
		#expect(AppSettings(defaults: defaults).linksAsActions)
		AppSettings(defaults: defaults).linksAsActions = false
		#expect(!AppSettings(defaults: defaults).linksAsActions)
	}

	@Test func liveUntilTurnedOff() throws {
		let defaults = try freshDefaults()
		#expect(AppSettings(defaults: defaults).liveUpdates)
		AppSettings(defaults: defaults).liveUpdates = false
		#expect(!AppSettings(defaults: defaults).liveUpdates)
	}

	@Test func soundsUntilTurnedOff() throws {
		let defaults = try freshDefaults()
		#expect(AppSettings(defaults: defaults).uiSounds)
		AppSettings(defaults: defaults).uiSounds = false
		#expect(!AppSettings(defaults: defaults).uiSounds)
	}
}
