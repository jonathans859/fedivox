import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

/// status.json was posted at 2026-12-15 08:37:58 UTC.
private let posted = Date(timeIntervalSince1970: 1_797_323_878)

private func environment(_ settings: TextSettings = .default, minutesLater: Double = 4) -> TextEnvironment {
	TextEnvironment(
		settings: settings,
		now: posted.addingTimeInterval(minutesLater * 60),
		locale: Locale(identifier: "en_US"),
		timeZone: TimeZone(identifier: "UTC") ?? .current
	)
}

private func status(_ name: String) throws -> Status {
	try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data(name))
}

private extension Dictionary where Key == String, Value == TemplateValue {
	func text(_ name: String) -> String? {
		if case .text(let text)? = self[name] { return text }
		return nil
	}
}

@Suite struct PostVariablesTests {
	@Test func aContentWarningHidesTextMediaAndPollByDefault() throws {
		let values = PostVariables.values(for: try status("status"), in: environment())
		#expect(values.text("content_warning") == "Flashing lights")
		#expect(values.text("text") == "")
		#expect(values["text_hidden"] == .flag(true))
		#expect(values.text("media") == "")
		#expect(values.text("poll") == "")
	}

	@Test func warningAndTextReadsEverything() throws {
		let values = PostVariables.values(for: try status("status"), in: environment(TextSettings(contentWarnings: .warningAndText)))
		#expect(values.text("content_warning") == "Flashing lights")
		#expect(values.text("text") == "Our new #accessibility video is out, @bob! :wave:")
		#expect(values.text("media") == "Video, 1 minute 24 seconds: A screen reader user scrolls through a timeline.")
		#expect(values.text("poll") == "Poll: Yes, 70%; No, 30%. 10 people, ends in 23 hours. You voted for Yes.")
		#expect(values.text("card") == "Link: Timeline tour, Video Example.")
	}

	@Test func textOnlyIgnoresTheWarning() throws {
		let values = PostVariables.values(for: try status("status"), in: environment(TextSettings(contentWarnings: .textOnly)))
		#expect(values.text("content_warning") == "")
		#expect(values["text_hidden"] == .flag(false))
		#expect(values.text("text")?.isEmpty == false)
	}

	@Test func authorTimeAndDetails() throws {
		let values = PostVariables.values(for: try status("status"), in: environment())
		#expect(values.text("author") == "Alice")
		#expect(values.text("handle") == "alice")
		#expect(values.text("time") == "4 minutes ago")
		// ICU versions differ in the joining words and the space before AM.
		let absolute = try #require(values.text("absolute_time"))
		#expect(absolute.contains("Dec 15, 2026") && absolute.contains("8:37"), "\(absolute)")
		#expect(values.text("visibility") == "")
		#expect(values["is_reply"] == .flag(true))
		#expect(values.text("reply_to") == "bob@other.example")
		#expect(values["edited"] == .flag(true))
		#expect(values.text("favourites") == "11 favourites")
		#expect(values.text("replies") == "2 replies")
		#expect(values["boosted"] == .flag(true))
		#expect(values["sensitive"] == .flag(true))
	}

	@Test(arguments: [
		(EmojiInNames.remove, "Alice"),
		(.readAsWords, "Alice wave"),
		(.keep, "Alice :wave:"),
	])
	func emojiInNames(setting: EmojiInNames, expected: String) throws {
		let values = PostVariables.values(for: try status("status"), in: environment(TextSettings(emojiInNames: setting)))
		#expect(values.text("author") == expected)
	}

	@Test func absoluteTimeFormatWhenChosen() throws {
		let values = PostVariables.values(for: try status("status"), in: environment(TextSettings(timeFormat: .absolute)))
		#expect(values.text("time") == values.text("absolute_time"))
	}

	@Test func aBoostReadsTheBoostedPostAndSaysWhoBoosted() throws {
		let values = PostVariables.values(for: try status("status-boost-of-quote"), in: environment())
		#expect(values.text("booster") == "Alice")
		#expect(values.text("author") == "bob")
		#expect(values.text("text") == "Agreed with this.")
		#expect(values.text("visibility") == "unlisted")
		#expect(values.text("quote_author") == "Carol")
		#expect(values.text("quote_text") == "The original thought.")
		#expect(values.text("quote_status") == nil)
	}

	@Test func everyCatalogNameIsKnownAndDescribed() {
		let names = PostVariables.catalog.map(\.name) + PostVariables.notificationCatalog.map(\.name)
		#expect(Set(names).count == names.count)
		for variable in PostVariables.catalog + PostVariables.notificationCatalog {
			#expect(variable.summary.hasSuffix("."), "\(variable.name)")
		}
	}

	@Test func valuesOnlyUseCatalogNames() throws {
		let known = Set(PostVariables.catalog.map(\.name) + PostVariables.notificationCatalog.map(\.name))
		let notifications = try MastodonJSON.decoder().decode([MastodonNotification].self, from: TestFixtures.data("notifications"))
		var used = Set(PostVariables.values(for: try status("status-boost-of-quote"), in: environment()).keys)
		used.formUnion(PostVariables.values(for: try status("status"), in: environment()).keys)
		for notification in notifications {
			used.formUnion(PostVariables.values(for: notification, in: environment()).keys)
		}
		#expect(used.subtracting(known).isEmpty, "\(used.subtracting(known))")
	}
}

@Suite struct RealDataVariablesTests {
	@Test func everyRealPostAndNotificationFillsTheBasics() throws {
		let decoder = MastodonJSON.decoder()
		let home = try decoder.decode([Status].self, from: TestFixtures.data("live-home"))
		let notifications = try decoder.decode([MastodonNotification].self, from: TestFixtures.data("live-notifications"))
		let env = TextEnvironment(now: Date(timeIntervalSince1970: 1_800_000_000), locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC") ?? .current)
		for status in home {
			let values = PostVariables.values(for: status, in: env)
			#expect(values.text("author")?.isEmpty == false, "\(status.id)")
			#expect(values.text("time")?.isEmpty == false, "\(status.id)")
			if status.reblog != nil {
				#expect(values.text("booster")?.isEmpty == false, "\(status.id)")
			}
		}
		for notification in notifications {
			let values = PostVariables.values(for: notification, in: env)
			#expect(values.text("actor")?.isEmpty == false, "\(notification.id)")
			#expect(values.text("action") != "sent a notification", "\(notification.id): \(notification.type.rawValue)")
		}
	}
}

@Suite struct NotificationVariablesTests {
	@Test func actorActionAndTheNotificationsOwnTime() throws {
		let notifications = try MastodonJSON.decoder().decode([MastodonNotification].self, from: TestFixtures.data("notifications"))
		// The mention arrived at 08:40:00, two minutes after `posted`... plus 2 s.
		let mention = PostVariables.values(for: notifications[0], in: environment(minutesLater: 12))
		#expect(mention.text("actor") == "bob")
		#expect(mention.text("action") == "mentioned you")
		#expect(mention.text("text") == "@alice hello!")
		#expect(mention.text("visibility") == "mentioned people only")
		#expect(mention.text("time") == "9 minutes ago")

		let follow = PostVariables.values(for: notifications[1], in: environment())
		#expect(follow.text("actor") == "Carol")
		#expect(follow.text("action") == "followed you")
		#expect(follow.text("text") == nil)

		let unknown = PostVariables.values(for: notifications[2], in: environment())
		#expect(unknown.text("action") == "sent a notification")
	}
}

@Suite struct SpokenTextTests {
	private let now = posted

	private func ago(_ seconds: Double) -> String {
		SpokenText.relativeTime(now.addingTimeInterval(-seconds), in: TextEnvironment(now: now, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC") ?? .current))
	}

	@Test func relativeTimes() {
		#expect(ago(5) == "just now")
		#expect(ago(-30) == "just now")
		#expect(ago(61) == "1 minute ago")
		#expect(ago(59 * 60) == "59 minutes ago")
		#expect(ago(3600) == "1 hour ago")
		#expect(ago(23 * 3600) == "23 hours ago")
		#expect(ago(86_400) == "1 day ago")
		#expect(ago(6 * 86_400) == "6 days ago")
		#expect(ago(8 * 86_400) == "Dec 7")
		#expect(ago(400 * 86_400) == "Nov 10, 2025")
	}

	@Test func durations() {
		#expect(SpokenText.duration(seconds: 45) == "45 seconds")
		#expect(SpokenText.duration(seconds: 83.648) == "1 minute 24 seconds")
		#expect(SpokenText.duration(seconds: 3720) == "1 hour 2 minutes")
		#expect(SpokenText.duration(seconds: 0.2) == "less than a second")
	}

	@Test func sentences() {
		#expect(SpokenText.sentence("A cat") == "A cat.")
		#expect(SpokenText.sentence("A cat!") == "A cat!")
		#expect(SpokenText.sentence("  ") == "")
	}

	@Test func shortcodes() {
		#expect(SpokenText.name(":blob_cat: Bea :ok:", username: "bea", emoji: .remove) == "Bea")
		#expect(SpokenText.name("Bea :x: a:bc:d", username: "bea", emoji: .remove) == "Bea :x: a:bc:d")
		#expect(SpokenText.name(":a::bb:", username: "bea", emoji: .remove) == ":a::bb:")
		#expect(SpokenText.name(":blob_cat: Bea", username: "bea", emoji: .readAsWords) == "blob cat Bea")
		#expect(SpokenText.name(":only:", username: "bea", emoji: .remove) == "bea")
		#expect(SpokenText.name("Time 10:30: soon", username: "t", emoji: .remove) == "Time 10:30: soon")
		#expect(SpokenText.name("", username: "bea", emoji: .keep) == "bea")
	}
}
