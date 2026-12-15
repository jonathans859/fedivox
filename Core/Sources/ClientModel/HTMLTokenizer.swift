/// One piece of an HTML fragment.
enum HTMLToken: Equatable {
	/// Text with entities already decoded.
	case text(String)
	/// Tag and attribute names are lowercased.
	case start(name: String, attributes: [String: String], selfClosing: Bool)
	case end(name: String)
}

/// Splits the sanitized HTML Mastodon sends into tags and text.
///
/// Not a full HTML5 parser: it handles what servers actually send (tags with
/// quoted or unquoted attributes, comments, entities) and never fails. Anything
/// it can't read as a tag is kept as text.
struct HTMLTokenizer: Sequence, IteratorProtocol {
	private let scalars: [Unicode.Scalar]
	private var position = 0

	init(_ html: String) {
		scalars = Array(html.unicodeScalars)
	}

	mutating func next() -> HTMLToken? {
		guard position < scalars.count else {
			return nil
		}
		if scalars[position] == "<", let tag = readTag() {
			return tag
		}
		return readText()
	}

	private mutating func readText() -> HTMLToken {
		var raw = String.UnicodeScalarView()
		// Always take at least one scalar, so a stray `<` can't stall the loop.
		repeat {
			raw.append(scalars[position])
			position += 1
		} while position < scalars.count && scalars[position] != "<"
		return .text(HTMLEntities.decode(String(raw)))
	}

	/// Reads a tag or comment starting at `<`. Returns nil, without moving, if
	/// what follows isn't one.
	private mutating func readTag() -> HTMLToken? {
		let start = position
		var index = position + 1
		guard index < scalars.count else { return nil }

		if matches("!--", at: index) {
			// Comments produce nothing; skip to `-->` and read on.
			var end = index + 3
			while end < scalars.count && !matches("-->", at: end) {
				end += 1
			}
			position = Swift.min(end + 3, scalars.count)
			return next() ?? .text("")
		}

		var closing = false
		if scalars[index] == "/" {
			closing = true
			index += 1
		}
		let nameStart = index
		while index < scalars.count, Self.isNameCharacter(scalars[index]) {
			index += 1
		}
		guard index > nameStart, Self.isLetter(scalars[nameStart]) else {
			return nil
		}
		let name = String(String.UnicodeScalarView(scalars[nameStart..<index])).lowercased()

		var attributes: [String: String] = [:]
		var selfClosing = false
		while index < scalars.count {
			let scalar = scalars[index]
			if scalar == ">" {
				position = index + 1
				return closing ? .end(name: name) : .start(name: name, attributes: attributes, selfClosing: selfClosing)
			}
			if scalar == "/" {
				selfClosing = true
				index += 1
				continue
			}
			if scalar.properties.isWhitespace {
				index += 1
				continue
			}
			selfClosing = false
			let attributeStart = index
			while index < scalars.count, !scalars[index].properties.isWhitespace, !"=>/".unicodeScalars.contains(scalars[index]) {
				index += 1
			}
			let attributeName = String(String.UnicodeScalarView(scalars[attributeStart..<index])).lowercased()
			var value = ""
			if index < scalars.count, scalars[index] == "=" {
				index += 1
				if index < scalars.count, scalars[index] == "\"" || scalars[index] == "'" {
					let quote = scalars[index]
					index += 1
					let valueStart = index
					while index < scalars.count, scalars[index] != quote {
						index += 1
					}
					value = String(String.UnicodeScalarView(scalars[valueStart..<Swift.min(index, scalars.count)]))
					index += 1
				} else {
					let valueStart = index
					while index < scalars.count, !scalars[index].properties.isWhitespace, scalars[index] != ">" {
						index += 1
					}
					value = String(String.UnicodeScalarView(scalars[valueStart..<index]))
				}
			}
			if !attributeName.isEmpty {
				attributes[attributeName] = HTMLEntities.decode(value)
			}
		}
		// Ran off the end without `>`: not a tag after all.
		position = start
		return nil
	}

	private func matches(_ text: String, at index: Int) -> Bool {
		let needle = Array(text.unicodeScalars)
		guard index + needle.count <= scalars.count else { return false }
		return Array(scalars[index..<index + needle.count]) == needle
	}

	private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
		("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar)
	}

	private static func isNameCharacter(_ scalar: Unicode.Scalar) -> Bool {
		isLetter(scalar) || ("0"..."9").contains(scalar) || scalar == "-"
	}
}

enum HTMLEntities {
	private static let named: [String: String] = [
		"amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
		"hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
	]

	/// Decodes named and numeric entities. Unknown ones stay as written.
	static func decode(_ text: String) -> String {
		guard text.contains("&") else { return text }
		var result = ""
		var rest = Substring(text)
		while let ampersand = rest.firstIndex(of: "&") {
			result += rest[..<ampersand]
			let afterAmpersand = rest.index(after: ampersand)
			guard let semicolon = rest[afterAmpersand...].prefix(12).firstIndex(of: ";") else {
				result += "&"
				rest = rest[afterAmpersand...]
				continue
			}
			let entity = rest[afterAmpersand..<semicolon]
			if let decoded = decodeEntity(entity) {
				result += decoded
			} else {
				result += rest[ampersand...semicolon]
			}
			rest = rest[rest.index(after: semicolon)...]
		}
		result += rest
		return result
	}

	private static func decodeEntity(_ entity: Substring) -> String? {
		if entity.hasPrefix("#") {
			let digits = entity.dropFirst()
			let value: UInt32?
			if digits.hasPrefix("x") || digits.hasPrefix("X") {
				value = UInt32(digits.dropFirst(), radix: 16)
			} else {
				value = UInt32(digits)
			}
			return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
		}
		return named[String(entity)]
	}
}
