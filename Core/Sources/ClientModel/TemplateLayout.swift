import Foundation

/// A template put together from parts instead of written syntax: fields,
/// the user's own text and separators, in an order the user can change.
///
/// Rendering is forgiving so a layout can't read badly. An empty field leaves
/// nothing behind. A separator only appears between two things that are
/// there; several in a row become the strongest of them.
public struct TemplateLayout: Sendable, Hashable, Codable {
	public var parts: [TemplatePart]

	public init(_ parts: [TemplatePart]) {
		self.parts = parts
	}

	/// Every field name the layout reads.
	public var names: Set<String> {
		Set(parts.compactMap { part in
			if case .field(let name, _, _) = part.kind { return name }
			return nil
		})
	}

	public func render(_ values: [String: TemplateValue]) -> String {
		var output = ""
		var hasContent = false
		var pending: Separator?
		for part in parts {
			switch part.kind {
			case .separator(let separator):
				// Only between two pieces of content: drop it at the start.
				if hasContent {
					pending = pending.map { Swift.max($0, separator) } ?? separator
				}
			case .field, .text:
				let content = part.content(values)
				guard !content.isEmpty else { continue }
				if hasContent {
					output += (pending ?? .space).joining(after: output)
				}
				output += content
				hasContent = true
				pending = nil
			}
		}
		return output
			.split(separator: "\n")
			.map { $0.split(separator: " ").joined(separator: " ") }
			.filter { !$0.isEmpty }
			.joined(separator: "\n")
	}
}

extension TemplateLayout {
	/// The layout written in the template language, as a start for writing
	/// one by hand. Fields with text around them become `{% if %}` blocks;
	/// separators become plain punctuation, which written templates don't
	/// drop when a field around them is empty.
	public var source: String {
		var text = ""
		for part in parts {
			switch part.kind {
			case .separator(let separator):
				text += separator.written
			case .text(let words):
				text += words
			case .field(let name, let before, let after):
				let before = before.trimmingCharacters(in: .whitespaces)
				let after = after.trimmingCharacters(in: .whitespaces)
				if before.isEmpty, after.isEmpty {
					text += "{{ \(name) }}"
				} else {
					var inner = before.isEmpty ? "" : before + " "
					inner += "{{ \(name) }}"
					if !after.isEmpty {
						let attaches = after.unicodeScalars.first.map { CharacterSet.punctuationCharacters.contains($0) } ?? false
						inner += attaches ? after : " " + after
					}
					text += "{% if \(name) %}\(inner){% endif %}"
				}
			}
		}
		return text
	}
}

extension Separator {
	/// How it's written in the template language.
	var written: String {
		switch self {
		case .space: " "
		case .comma: ", "
		case .colon: ": "
		case .fullStop: ". "
		case .newLine: "\n"
		}
	}
}

/// One piece of a layout.
public struct TemplatePart: Sendable, Hashable, Codable, Identifiable {
	public enum Kind: Sendable, Hashable, Codable {
		/// A value, with text around it that appears only when it has one.
		/// A true/false field shows only its text, when it's true.
		case field(String, before: String = "", after: String = "")
		/// The user's own words, always shown.
		case text(String)
		case separator(Separator)
	}

	public var id: UUID
	public var kind: Kind

	public init(_ kind: Kind, id: UUID = UUID()) {
		self.id = id
		self.kind = kind
	}

	public static func field(_ name: String, before: String = "", after: String = "") -> TemplatePart {
		TemplatePart(.field(name, before: before, after: after))
	}

	public static func text(_ text: String) -> TemplatePart {
		TemplatePart(.text(text))
	}

	public static func separator(_ separator: Separator) -> TemplatePart {
		TemplatePart(.separator(separator))
	}

	/// Equal when they read the same; the id only tells list rows apart.
	public static func == (lhs: TemplatePart, rhs: TemplatePart) -> Bool {
		lhs.kind == rhs.kind
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(kind)
	}

	/// What the part adds for these values; empty when it adds nothing.
	func content(_ values: [String: TemplateValue]) -> String {
		switch kind {
		case .separator:
			return ""
		case .text(let text):
			return text.trimmingCharacters(in: .whitespaces)
		case .field(let name, let before, let after):
			guard let value = values[name], value.isTrue else { return "" }
			var result = before.trimmingCharacters(in: .whitespaces)
			let text = value.text
			if !text.isEmpty {
				result += result.isEmpty ? text : " " + text
			}
			let tail = after.trimmingCharacters(in: .whitespaces)
			if let first = tail.unicodeScalars.first {
				// "Alice:" but "3 boosts".
				let attaches = CharacterSet.punctuationCharacters.contains(first) || result.isEmpty
				result += attaches ? tail : " " + tail
			}
			return result
		}
	}
}

/// What goes between two parts. Ordered from weakest to strongest: when
/// several meet because the parts between them are empty, the strongest wins.
public enum Separator: String, Sendable, Hashable, Codable, CaseIterable, Comparable {
	case space
	case comma
	case colon
	case fullStop
	case newLine

	/// For the builder's list and its VoiceOver labels.
	public var name: String {
		switch self {
		case .space: "Space"
		case .comma: "Comma"
		case .colon: "Colon"
		case .fullStop: "Full stop"
		case .newLine: "New line"
		}
	}

	public static func < (lhs: Separator, rhs: Separator) -> Bool {
		allCases.firstIndex(of: lhs) ?? 0 < allCases.firstIndex(of: rhs) ?? 0
	}

	/// The text to add after `previous`. A full stop or colon isn't doubled
	/// when the text already ends a sentence.
	func joining(after previous: String) -> String {
		let endsSentence = previous.last.map { ".!?…:".contains($0) } ?? false
		switch self {
		case .space: return " "
		case .comma: return previous.last.map { ",.!?…:".contains($0) } == true ? " " : ", "
		case .colon: return endsSentence ? " " : ": "
		case .fullStop: return endsSentence ? " " : ". "
		case .newLine: return "\n"
		}
	}
}
