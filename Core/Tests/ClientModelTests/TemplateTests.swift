import Foundation
import Testing
@testable import ClientModel

@Suite struct TemplateRenderingTests {
	private func render(_ source: String, _ values: [String: TemplateValue]) throws -> String {
		try Template(source).render(values)
	}

	@Test func insertsValues() throws {
		#expect(try render("{{ author }}: {{content}}", ["author": "Alice", "content": "Hi"]) == "Alice: Hi")
	}

	@Test func numbersUseTheDevicesNumberFormat() throws {
		// "1,234" in English, "1.234" on a German device: VoiceOver reads either right.
		#expect(try render("{{ boosts }} boosts", ["boosts": 1234]) == "\(1234.formatted()) boosts")
	}

	@Test func unknownNamesAreEmptyAndFalse() throws {
		#expect(try render("A{{ nothing }}B{% if nothing %}x{% endif %}", [:]) == "AB")
	}

	@Test(arguments: [
		(TemplateValue.text(""), false), ("x", true), (0, false), (3, true), (false, false), (true, true),
	])
	func truthiness(value: TemplateValue, expected: Bool) throws {
		#expect(try render("{% if v %}yes{% else %}no{% endif %}", ["v": value]) == (expected ? "yes" : "no"))
	}

	@Test func elifPicksTheFirstTrueBranch() throws {
		let template = try Template("{% if a %}A{% elif b %}B{% elif c %}C{% else %}none{% endif %}")
		#expect(template.render(["b": true, "c": true]) == "B")
		#expect(template.render(["c": true]) == "C")
		#expect(template.render([:]) == "none")
	}

	@Test func notAndOr() throws {
		let template = try Template("{% if a or b and not c %}yes{% else %}no{% endif %}")
		#expect(template.render(["a": true, "c": true]) == "yes")
		#expect(template.render(["b": true]) == "yes")
		#expect(template.render(["b": true, "c": true]) == "no")
		#expect(try render("{% if not not a %}yes{% endif %}", ["a": true]) == "yes")
	}

	@Test func ifsNest() throws {
		let source = "{% if a %}a{% if b %}b{% else %}!b{% endif %}{% else %}!a{% endif %}"
		let template = try Template(source)
		#expect(template.render(["a": true, "b": true]) == "ab")
		#expect(template.render(["a": true]) == "a!b")
		#expect(template.render([:]) == "!a")
	}

	@Test func emptyValuesDontLeaveDoubleSpaces() throws {
		#expect(try render("{{ a }} {{ b }} {{ c }}", ["a": "one", "c": "three"]) == "one three")
		#expect(try render("  {{ a }}  \n  {{ b }}  ", ["a": "x", "b": "y"]) == "x\ny")
	}

	@Test func emptyLinesAreDropped() throws {
		let source = "{{ a }}\n{% if b %}\n{{ b }}\n{% endif %}\n\n{{ c }}\n"
		#expect(try render(source, ["a": "one", "c": "three"]) == "one\nthree")
		#expect(try render(source, ["a": "one", "b": "two", "c": "three"]) == "one\ntwo\nthree")
		#expect(try render("{{ text }}", ["text": "para one\n\npara two"]) == "para one\npara two")
	}

	@Test func commentsAndLoneBracesAreFine() throws {
		#expect(try render("{# a note #}{a} {{ x }} }", ["x": "y"]) == "{a} y }")
	}

	@Test func namesAreCollected() throws {
		#expect(try Template("{{ a }}{% if b and not c %}{% endif %}").names == ["a", "b", "c"])
	}
}

@Suite struct TemplateErrorTests {
	private func problem(_ source: String) -> TemplateError? {
		do {
			_ = try Template(source)
			return nil
		} catch {
			return error
		}
	}

	@Test func unclosedValue() {
		#expect(problem("Hi {{ author")?.message == "Line 1: {{ is never closed with }}.")
	}

	@Test func missingEndifNamesTheLineOfTheIf() {
		#expect(problem("one\n{% if a %}\nthree")?.message == "Line 2: The {% if %} here has no {% endif %}.")
	}

	@Test func strayStatements() {
		#expect(problem("{% endif %}")?.message == "Line 1: {% endif %} has no {% if %} before it.")
		#expect(problem("{% for x in y %}")?.message == "Line 1: \u{201C}{% for x in y %}\u{201D} isn't understood. Use if, elif, else or endif.")
	}

	@Test func badNames() {
		#expect(problem("{{ }}")?.problem == "{{ }} needs a name inside it.")
		#expect(problem("{{ a b }}")?.problem == "\u{201C}a b\u{201D} isn't a name. Names use letters, digits and underscores.")
		#expect(problem("{% if %}{% endif %}")?.problem == "{% if %} needs a name to check.")
		#expect(problem("{% if a and %}{% endif %}")?.problem == "{% if %} can't check nothing. Use a name, with not, and or or between names.")
	}

	@Test func elseMustBeLast() {
		#expect(problem("{% if a %}{% else %}{% elif b %}{% endif %}")?.message == "Line 1: {% elif %} can't come after {% else %}.")
	}

	@Test func lineNumbersCountEarlierLines() {
		#expect(problem("a\nb\n{{ x\n")?.line == 3)
		#expect(problem("{# a\nmultiline comment #}\n{% endif %}")?.line == 3)
	}
}
