import Foundation
import Testing
@testable import ClientModel

@Suite struct TemplateLayoutTests {
	private let values: [String: TemplateValue] = [
		"author": "Alice", "text": "Hello there", "time": "4 minutes ago",
		"warning": "", "edited": true, "pinned": false, "visibility": "",
		"ends": "Done!", "boosts": "3 boosts",
	]

	private func render(_ parts: [TemplatePart]) -> String {
		TemplateLayout(parts).render(values)
	}

	@Test func partsWithoutSeparatorsAreJoinedBySpaces() {
		#expect(render([.field("author"), .text("says"), .field("text")]) == "Alice says Hello there")
	}

	@Test func separatorsGoBetweenParts() {
		#expect(render([.field("author"), .separator(.colon), .field("text"), .separator(.newLine), .field("time")])
			== "Alice: Hello there\n4 minutes ago")
	}

	@Test func emptyFieldsLeaveNoSeparatorBehind() {
		#expect(render([.field("time"), .separator(.comma), .field("visibility"), .separator(.comma), .field("boosts")])
			== "4 minutes ago, 3 boosts")
		#expect(render([.separator(.newLine), .field("warning"), .separator(.comma), .field("author"), .separator(.fullStop)])
			== "Alice")
	}

	@Test func theStrongestOfSeveralSeparatorsWins() {
		#expect(render([.field("author"), .separator(.comma), .field("warning"), .separator(.newLine), .field("text")])
			== "Alice\nHello there")
	}

	@Test func punctuationIsNotDoubled() {
		#expect(render([.field("ends"), .separator(.fullStop), .field("author")]) == "Done! Alice")
		#expect(render([.field("ends"), .separator(.comma), .field("author")]) == "Done! Alice")
		#expect(render([.field("author", after: ":"), .separator(.colon), .field("text")]) == "Alice: Hello there")
	}

	@Test func textAroundAFieldOnlyAppearsWithIt() {
		#expect(render([.field("author", before: "From", after: ","), .field("text")]) == "From Alice, Hello there")
		#expect(render([.field("warning", before: "Content warning:"), .field("text")]) == "Hello there")
		#expect(render([.field("author", after: "wrote")]) == "Alice wrote")
	}

	@Test func trueFalseFieldsShowTheirTextWhenTrue() {
		#expect(render([.field("time"), .separator(.comma), .field("edited", before: "edited"), .separator(.comma), .field("pinned", before: "pinned")])
			== "4 minutes ago, edited")
	}

	@Test func unknownFieldsAreEmpty() {
		#expect(render([.field("nope", before: "x"), .field("author")]) == "Alice")
	}

	@Test func ownTextIsTrimmedAndBlankTextVanishes() {
		#expect(render([.text("  Hi  "), .text("   "), .field("author")]) == "Hi Alice")
	}

	@Test func layoutsSurviveSavingAndLoading() throws {
		let layout = PostTemplates.defaultLayouts[.post] ?? TemplateLayout([])
		let data = try JSONEncoder().encode(TemplateDefinition.layout(layout))
		let loaded = try JSONDecoder().decode(TemplateDefinition.self, from: data)
		#expect(loaded == .layout(layout))
		guard case .layout(let loadedLayout) = loaded else { return }
		#expect(loadedLayout.parts.map(\.id) == layout.parts.map(\.id))
	}

	@Test func separatorNamesAndOrder() {
		#expect(Separator.allCases.map(\.name) == ["Space", "Comma", "Colon", "Full stop", "New line"])
		#expect(Separator.comma < Separator.newLine)
	}

	@Test func catalogPartsCarryTheirSuggestedText() {
		let edited = PostVariables.catalog.first { $0.name == "edited" }
		#expect(edited?.part == .field("edited", before: "edited"))
		for variable in PostVariables.catalog where variable.summary.hasPrefix("True") {
			#expect(!variable.suggestedBefore.isEmpty, "\(variable.name) would add nothing")
		}
	}
}
