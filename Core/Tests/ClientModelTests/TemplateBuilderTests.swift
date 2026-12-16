import Foundation
import Testing
@testable import ClientModel

@MainActor
@Suite(.serialized) struct TemplateBuilderTests {
	private func freshDefaults() throws -> UserDefaults {
		let defaults = try #require(UserDefaults(suiteName: "TemplateBuilderTests"))
		defaults.removePersistentDomain(forName: "TemplateBuilderTests")
		return defaults
	}

	@Test func textOptionsSurviveARestart() throws {
		let defaults = try freshDefaults()
		AppearanceCheck.change(PostAppearance(defaults: defaults))
		let again = PostAppearance(defaults: defaults)
		#expect(again.text.timeFormat == .absolute)
		#expect(again.text.emojiInNames == .readAsWords)
	}

	@Test func savesOnlyChangedTemplates() throws {
		let defaults = try freshDefaults()
		let appearance = PostAppearance(defaults: defaults)
		#expect(defaults.data(forKey: PostAppearance.Keys.templates) == nil)
		let builder = TemplateBuilder(kind: .post, appearance: appearance)
		builder.add(.text("end"))
		let stored = try #require(defaults.data(forKey: PostAppearance.Keys.templates))
		let decoded = try JSONDecoder().decode([String: TemplateDefinition].self, from: stored)
		#expect(Set(decoded.keys) == ["post"])
		let again = PostAppearance(defaults: defaults)
		#expect(again.templates.definitions[.post] == appearance.templates.definitions[.post])
		#expect(again.templates.definitions[.boost] == PostTemplates.default.definitions[.boost])
	}

	@Test func unreadableStoredValuesGiveTheDefaults() throws {
		let defaults = try freshDefaults()
		defaults.set(Data("nonsense".utf8), forKey: PostAppearance.Keys.text)
		defaults.set(Data("nonsense".utf8), forKey: PostAppearance.Keys.templates)
		let appearance = PostAppearance(defaults: defaults)
		#expect(appearance.text == .default)
		#expect(appearance.templates.definitions == PostTemplates.default.definitions)
	}

	@Test func namesPartsForVoiceOver() throws {
		let builder = TemplateBuilder(kind: .post, appearance: PostAppearance(defaults: try freshDefaults()))
		#expect(builder.label(for: .field("author")) == "Author")
		#expect(builder.label(for: .field("content_warning", before: "Content warning:")) == "Content warning, with Content warning: before")
		#expect(builder.label(for: .field("booster", after: "boosted")) == "Booster, with boosted after")
		#expect(builder.label(for: .separator(.comma)) == "Comma")
		#expect(builder.label(for: .text("says")) == "Text: says")
	}

	@Test func movesPartsAndSaysWhere() throws {
		let builder = TemplateBuilder(kind: .post, appearance: PostAppearance(defaults: try freshDefaults()))
		let first = try #require(builder.parts.first)
		#expect(builder.move(first.id, by: -1) == nil)
		#expect(builder.move(first.id, by: 1) == 2)
		#expect(builder.parts[1].id == first.id)
		builder.move(fromOffsets: IndexSet(integer: 1), toOffset: 0)
		#expect(builder.parts[0].id == first.id)
	}

	@Test func previewFollowsTheParts() throws {
		let appearance = PostAppearance(defaults: try freshDefaults())
		let builder = TemplateBuilder(kind: .post, appearance: appearance)
		#expect(builder.preview.hasPrefix("Alice"))
		for part in builder.parts {
			builder.remove(part.id)
		}
		// Nothing left: it reads like posts without a template.
		#expect(builder.preview == "Alice: The first snow fell on the harbour this morning.")
		builder.add(.field("text"))
		builder.add(.separator(.newLine))
		builder.add(.field("author", before: "by"))
		#expect(builder.preview == "The first snow fell on the harbour this morning.\nby Alice")
	}

	@Test func writtenByHandWithMistakesReadOut() throws {
		let appearance = PostAppearance(defaults: try freshDefaults())
		let builder = TemplateBuilder(kind: .boost, appearance: appearance)
		builder.writeByHand()
		#expect(builder.mode == .written)
		#expect(builder.source.contains("{{ author }}"))
		#expect(builder.problem == nil)
		#expect(builder.preview.contains("Carol"))
		builder.source = "{% if author %}{{ author }}"
		#expect(builder.problem?.hasPrefix("Line 1:") == true)
		builder.source = "{{ booster }} boosted {{ author }}"
		#expect(builder.preview == "Carol boosted Alice")
		builder.resetToDefault()
		#expect(builder.mode == .parts)
		#expect(appearance.templates.definitions[.boost] == PostTemplates.default.definitions[.boost])
	}

	@Test func layoutsWriteAsSyntax() {
		let layout = TemplateLayout([.field("author"), .separator(.colon), .field("content_warning", before: "Warning"), .field("booster", after: "boosted")])
		#expect(layout.source == "{{ author }}: {% if content_warning %}Warning {{ content_warning }}{% endif %}{% if booster %}{{ booster }} boosted{% endif %}")
	}
}

@MainActor
private enum AppearanceCheck {
	static func change(_ appearance: PostAppearance) {
		appearance.text.timeFormat = .absolute
		appearance.text.emojiInNames = .readAsWords
	}
}
