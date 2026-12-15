import Foundation

/// A text template in a small Jinja-style language:
///
/// - `{{ name }}` inserts a value.
/// - `{% if name %}…{% elif other %}…{% else %}…{% endif %}` chooses text;
///   conditions may use `not`, `and` and `or` (`and` binds tighter).
/// - `{# … #}` is a comment.
///
/// A value is true when it's non-empty text, a number other than 0, or `true`.
/// Unknown names are empty and false, so a template written for a newer
/// version still renders. Parsing reports mistakes as sentences that make
/// sense read aloud, with the line they're on.
public struct Template: Sendable, Hashable {
	public let source: String
	private let nodes: [Node]

	/// Every name the template reads, for checking it against the known ones.
	public let names: Set<String>

	public init(_ source: String) throws(TemplateError) {
		var parser = TemplateParser(source)
		self.source = source
		self.nodes = try parser.parse()
		self.names = parser.names
	}

	/// The text with values filled in. Runs of spaces left by empty values
	/// collapse to one, and spaces at the start and end of lines are trimmed.
	public func render(_ values: [String: TemplateValue]) -> String {
		var output = ""
		Self.render(nodes, values: values, into: &output)
		return Self.tidy(output)
	}

	private static func render(_ nodes: [Node], values: [String: TemplateValue], into output: inout String) {
		for node in nodes {
			switch node {
			case .text(let text):
				output += text
			case .value(let name):
				output += values[name]?.text ?? ""
			case .choice(let branches, let otherwise):
				if let branch = branches.first(where: { $0.condition.isTrue(in: values) }) {
					render(branch.body, values: values, into: &output)
				} else {
					render(otherwise, values: values, into: &output)
				}
			}
		}
	}

	private static func tidy(_ text: String) -> String {
		let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
			line.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
		}
		return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
	}

	public static func == (lhs: Template, rhs: Template) -> Bool {
		lhs.source == rhs.source
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(source)
	}
}

/// What a template name stands for.
public enum TemplateValue: Sendable, Hashable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral {
	case text(String)
	case number(Int)
	case flag(Bool)

	public init(stringLiteral value: String) { self = .text(value) }
	public init(integerLiteral value: Int) { self = .number(value) }
	public init(booleanLiteral value: Bool) { self = .flag(value) }

	/// How the value reads when inserted. Numbers are formatted for speech
	/// ("1,234"), flags insert nothing.
	var text: String {
		switch self {
		case .text(let text): text
		case .number(let number): number.formatted()
		case .flag: ""
		}
	}

	var isTrue: Bool {
		switch self {
		case .text(let text): !text.isEmpty
		case .number(let number): number != 0
		case .flag(let flag): flag
		}
	}
}

/// A mistake in a template, described for the person who wrote it.
public struct TemplateError: Error, Sendable, Hashable {
	/// 1-based.
	public let line: Int
	/// A whole sentence without the line number.
	public let problem: String

	/// "Line 3: …", ready to show and speak.
	public var message: String {
		"Line \(line): \(problem)"
	}
}

// MARK: - Syntax tree

indirect enum Node: Sendable {
	case text(String)
	case value(String)
	case choice(branches: [Branch], otherwise: [Node])
}

struct Branch: Sendable {
	let condition: Condition
	let body: [Node]
}

indirect enum Condition: Sendable {
	case name(String)
	case not(Condition)
	case and(Condition, Condition)
	case or(Condition, Condition)

	func isTrue(in values: [String: TemplateValue]) -> Bool {
		switch self {
		case .name(let name): values[name]?.isTrue ?? false
		case .not(let inner): !inner.isTrue(in: values)
		case .and(let a, let b): a.isTrue(in: values) && b.isTrue(in: values)
		case .or(let a, let b): a.isTrue(in: values) || b.isTrue(in: values)
		}
	}
}

// MARK: - Parsing

private struct TemplateParser {
	private enum Piece {
		case text(String)
		case value(String, line: Int)
		case statement(String, line: Int)
	}

	private var pieces: [Piece] = []
	private var index = 0
	private let source: String
	private(set) var names: Set<String> = []

	init(_ source: String) {
		self.source = source
	}

	mutating func parse() throws(TemplateError) -> [Node] {
		pieces = try Self.split(source)
		let nodes = try parseBlock(endingAt: [])
		return nodes.nodes
	}

	/// Cuts the source into literal text, `{{ }}` and `{% %}`, dropping comments.
	private static func split(_ source: String) throws(TemplateError) -> [Piece] {
		var pieces: [Piece] = []
		var rest = Substring(source)
		var line = 1
		while let open = rest.range(of: "{") {
			let after = rest[open.upperBound...]
			let kind = after.first
			guard kind == "{" || kind == "%" || kind == "#" else {
				// A lone brace is just text.
				pieces.append(.text(String(rest[..<open.upperBound])))
				line += rest[..<open.upperBound].count { $0 == "\n" }
				rest = after
				continue
			}
			let before = rest[..<open.lowerBound]
			if !before.isEmpty {
				pieces.append(.text(String(before)))
				line += before.count { $0 == "\n" }
			}
			let closer = kind == "{" ? "}}" : kind == "%" ? "%}" : "#}"
			let inside = after.dropFirst()
			guard let close = inside.range(of: closer) else {
				let opener = "{" + String(kind ?? "{")
				throw TemplateError(line: line, problem: "\(opener) is never closed with \(closer).")
			}
			let content = inside[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
			switch kind {
			case "{": pieces.append(.value(content, line: line))
			case "%": pieces.append(.statement(content, line: line))
			default: break
			}
			line += inside[..<close.lowerBound].count { $0 == "\n" }
			rest = inside[close.upperBound...]
		}
		if !rest.isEmpty {
			pieces.append(.text(String(rest)))
		}
		return pieces
	}

	private struct Block {
		var nodes: [Node]
		/// The statement that ended the block, and its line.
		var end: (keyword: String, argument: String, line: Int)?
	}

	private mutating func parseBlock(endingAt keywords: Set<String>) throws(TemplateError) -> Block {
		var nodes: [Node] = []
		while index < pieces.count {
			let piece = pieces[index]
			index += 1
			switch piece {
			case .text(let text):
				nodes.append(.text(text))
			case .value(let name, let line):
				guard Self.isName(name) else {
					let problem = name.isEmpty
						? "{{ }} needs a name inside it."
						: "\u{201C}\(name)\u{201D} isn't a name. Names use letters, digits and underscores."
					throw TemplateError(line: line, problem: problem)
				}
				names.insert(name)
				nodes.append(.value(name))
			case .statement(let statement, let line):
				let (keyword, argument) = Self.keyword(of: statement)
				if keywords.contains(keyword) {
					return Block(nodes: nodes, end: (keyword, argument, line))
				}
				switch keyword {
				case "if":
					nodes.append(try parseIf(condition: argument, line: line))
				case "elif", "else", "endif":
					throw TemplateError(line: line, problem: "{% \(keyword) %} has no {% if %} before it.")
				default:
					throw TemplateError(line: line, problem: "\u{201C}{% \(statement) %}\u{201D} isn't understood. Use if, elif, else or endif.")
				}
			}
		}
		return Block(nodes: nodes, end: nil)
	}

	private mutating func parseIf(condition: String, line: Int) throws(TemplateError) -> Node {
		var branches: [Branch] = []
		var otherwise: [Node] = []
		var condition = try parseCondition(condition, keyword: "if", line: line)
		while true {
			let block = try parseBlock(endingAt: ["elif", "else", "endif"])
			guard let end = block.end else {
				throw TemplateError(line: line, problem: "The {% if %} here has no {% endif %}.")
			}
			branches.append(Branch(condition: condition, body: block.nodes))
			switch end.keyword {
			case "elif":
				condition = try parseCondition(end.argument, keyword: "elif", line: end.line)
			case "else":
				let rest = try parseBlock(endingAt: ["endif", "elif", "else"])
				guard let last = rest.end else {
					throw TemplateError(line: line, problem: "The {% if %} here has no {% endif %}.")
				}
				guard last.keyword == "endif" else {
					throw TemplateError(line: last.line, problem: "{% \(last.keyword) %} can't come after {% else %}.")
				}
				otherwise = rest.nodes
				return .choice(branches: branches, otherwise: otherwise)
			default:
				return .choice(branches: branches, otherwise: otherwise)
			}
		}
	}

	/// `a or b and not c`: `or` splits first, so `and` binds tighter.
	private mutating func parseCondition(_ text: String, keyword: String, line: Int) throws(TemplateError) -> Condition {
		let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
		guard !words.isEmpty else {
			throw TemplateError(line: line, problem: "{% \(keyword) %} needs a name to check.")
		}
		return try parseOr(words[...], keyword: keyword, line: line)
	}

	private mutating func parseOr(_ words: ArraySlice<String>, keyword: String, line: Int) throws(TemplateError) -> Condition {
		let parts = words.split(separator: "or", omittingEmptySubsequences: false)
		var result = try parseAnd(parts[0], keyword: keyword, line: line)
		for part in parts.dropFirst() {
			result = .or(result, try parseAnd(part, keyword: keyword, line: line))
		}
		return result
	}

	private mutating func parseAnd(_ words: ArraySlice<String>, keyword: String, line: Int) throws(TemplateError) -> Condition {
		let parts = words.split(separator: "and", omittingEmptySubsequences: false)
		var result = try parseNot(parts[0], keyword: keyword, line: line)
		for part in parts.dropFirst() {
			result = .and(result, try parseNot(part, keyword: keyword, line: line))
		}
		return result
	}

	private mutating func parseNot(_ words: ArraySlice<String>, keyword: String, line: Int) throws(TemplateError) -> Condition {
		var words = words
		var negations = 0
		while words.first == "not" {
			negations += 1
			words = words.dropFirst()
		}
		guard words.count == 1, let name = words.first, Self.isName(name) else {
			let shown = words.isEmpty ? "nothing" : "\u{201C}\(words.joined(separator: " "))\u{201D}"
			throw TemplateError(line: line, problem: "{% \(keyword) %} can't check \(shown). Use a name, with not, and or or between names.")
		}
		names.insert(name)
		var condition = Condition.name(name)
		for _ in 0..<negations {
			condition = .not(condition)
		}
		return condition
	}

	private static func keyword(of statement: String) -> (String, String) {
		let trimmed = statement.trimmingCharacters(in: .whitespaces)
		guard let space = trimmed.firstIndex(where: \.isWhitespace) else {
			return (trimmed, "")
		}
		return (String(trimmed[..<space]), trimmed[space...].trimmingCharacters(in: .whitespaces))
	}

	private static func isName(_ text: String) -> Bool {
		guard let first = text.unicodeScalars.first, first == "_" || first.properties.isAlphabetic,
			!["if", "elif", "else", "endif", "not", "and", "or"].contains(text)
		else {
			return false
		}
		return text.unicodeScalars.allSatisfy { $0 == "_" || $0.properties.isAlphabetic || ("0"..."9").contains($0) }
	}
}
