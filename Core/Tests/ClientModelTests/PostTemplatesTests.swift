import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@Suite struct PostTemplatesTests {
	/// Four minutes after status.json was posted, in English and UTC.
	private let environment = TextEnvironment(
		now: Date(timeIntervalSince1970: 1_797_323_878 + 240),
		locale: Locale(identifier: "en_US"),
		timeZone: TimeZone(identifier: "UTC") ?? .current
	)

	private func status(_ name: String) throws -> Status {
		try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data(name))
	}

	@Test func everyKindHasADefaultLayout() {
		for kind in TemplateKind.allCases {
			#expect(PostTemplates.defaultLayouts[kind]?.parts.isEmpty == false, "\(kind)")
			#expect(PostTemplates.default.definitions[kind] == PostTemplates.defaultLayouts[kind].map(TemplateDefinition.layout))
		}
	}

	@Test func defaultsOnlyUseKnownNames() {
		let known = Set(PostVariables.catalog.map(\.name) + PostVariables.notificationCatalog.map(\.name))
		for (kind, layout) in PostTemplates.defaultLayouts {
			#expect(layout.names.subtracting(known).isEmpty, "\(kind): \(layout.names.subtracting(known))")
		}
	}

	@Test func aPostBehindAWarningReadsWhoWarningAndWhen() throws {
		let label = PostTemplates.default.label(for: try status("status"), in: environment)
		#expect(label == "Alice, replying to bob@other.example\nContent warning: Flashing lights\n4 minutes ago, edited")
	}

	@Test func aPostWithEverythingShown() throws {
		var env = environment
		env.settings.contentWarnings = .textOnly
		let label = PostTemplates.default.label(for: try status("status"), in: env)
		#expect(label == """
			Alice, replying to bob@other.example
			Our new #accessibility video is out, @bob! :wave:
			Video, 1 minute 24 seconds: A screen reader user scrolls through a timeline.
			Poll: Yes, 70%; No, 30%. 10 people, ends in 23 hours. You voted for Yes.
			Link: Timeline tour, Video Example.
			4 minutes ago, edited
			""")
	}

	@Test func aBoostOfAQuote() throws {
		let label = PostTemplates.default.label(for: try status("status-boost-of-quote"), in: environment)
		#expect(label.hasPrefix("Alice boosted bob\nAgreed with this.\nQuoting Carol: The original thought.\n"))
	}

	@Test func notifications() throws {
		let notifications = try MastodonJSON.decoder().decode([MastodonNotification].self, from: TestFixtures.data("notifications"))
		let labels = notifications.map { PostTemplates.default.label(for: $0, in: environment) }
		#expect(labels[0].hasPrefix("bob mentioned you\n@alice hello!\n"))
		#expect(labels[1].hasPrefix("Carol followed you\n"))
		#expect(labels[1].split(separator: "\n").count == 2)
	}

	@Test func aBrokenWrittenTemplateFallsBackAndReportsItsMistake() throws {
		var templates = PostTemplates()
		templates.set(.written("{{ author }} {% if text %}"), for: .post)
		#expect(templates.error(for: .post)?.message == "Line 1: The {% if %} here has no {% endif %}.")
		var env = environment
		env.settings.contentWarnings = .textOnly
		#expect(templates.label(for: try status("status"), in: env) == "Alice: Our new #accessibility video is out, @bob! :wave:")
		#expect(templates.label(for: try status("status"), in: environment) == "Alice: Content warning: Flashing lights")

		templates.resetToDefault(.post)
		#expect(templates.error(for: .post) == nil)
		#expect(templates.definitions[.post] == PostTemplates.default.definitions[.post])
	}

	@Test func anEmptyLayoutStillReadsSomething() throws {
		let templates = PostTemplates([.post: .layout(TemplateLayout([]))])
		#expect(templates.label(for: try status("status"), in: environment) == "Alice: Content warning: Flashing lights")
	}

	@Test func customTemplatesReplaceOnlyTheirKind() throws {
		let templates = PostTemplates([.post: .written("{{ handle }} says {{ text }}")])
		#expect(templates.definitions[.boost] == PostTemplates.default.definitions[.boost])
		var env = environment
		env.settings.contentWarnings = .textOnly
		#expect(templates.label(for: try status("status"), in: env) == "alice says Our new #accessibility video is out, @bob! :wave:")
	}

	@Test func realTimelineLabelsAreShortAndClean() throws {
		let home = try MastodonJSON.decoder().decode([Status].self, from: TestFixtures.data("live-home"))
		for status in home {
			let label = PostTemplates.default.label(for: status, in: environment)
			#expect(!label.isEmpty)
			#expect(!label.contains("\n\n"), "\(status.id)")
			#expect(!label.contains("{"), "\(status.id)")
			#expect(!label.hasPrefix(" ") && !label.hasSuffix(" "), "\(status.id)")
		}
	}
}
