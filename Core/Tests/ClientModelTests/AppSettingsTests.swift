import Foundation
import MastodonAPI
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
}

@MainActor
@Suite(.serialized) struct TabSettingsTests {
	private func freshDefaults() throws -> UserDefaults {
		let defaults = try #require(UserDefaults(suiteName: "TabSettingsTests"))
		defaults.removePersistentDomain(forName: "TabSettingsTests")
		return defaults
	}

	@Test func startsWithHomeNotificationsAndTimelines() throws {
		#expect(AppSettings(defaults: try freshDefaults()).tabs == [.home, .notifications, .timelines])
	}

	@Test func addsRemovesAndKeepsTabs() throws {
		let defaults = try freshDefaults()
		let settings = AppSettings(defaults: defaults)
		let list = AppTab.list(MastodonList(id: "42", title: "Friends"))
		settings.toggleTab(list)
		settings.toggleTab(.notifications)
		#expect(settings.tabs == [.home, .timelines, list])
		#expect(AppSettings(defaults: defaults).tabs == [.home, .timelines, list])
	}

	@Test func timelinesCantBeRemoved() throws {
		let settings = AppSettings(defaults: try freshDefaults())
		settings.toggleTab(.timelines)
		#expect(settings.hasTab(.timelines))
		settings.tabs = [.home]
		#expect(settings.tabs == [.home, .timelines])
	}

	@Test func movesOnePlaceAtATime() throws {
		let settings = AppSettings(defaults: try freshDefaults())
		#expect(settings.moveTab(.timelines, by: -1) == 2)
		#expect(settings.tabs == [.home, .timelines, .notifications])
		#expect(settings.moveTab(.home, by: -1) == nil)
		#expect(settings.moveTab(.notifications, by: 1) == nil)
	}

	@Test func hashtagsMatchWhateverTheirCase() throws {
		let settings = AppSettings(defaults: try freshDefaults())
		settings.toggleTab(.hashtag("Swift"))
		#expect(settings.hasTab(.hashtag("swift")))
		settings.tabs += [.hashtag("SWIFT")]
		#expect(settings.tabs.count == 4)
	}
}
