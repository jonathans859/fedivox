import Foundation

/// Whether VoiceOver reads a post in the language it's tagged with.
public enum PostLanguageReading: String, Sendable, Hashable, CaseIterable {
	/// Everything in the device's voice.
	case off
	/// The post's text and content warning in its language, the rest in
	/// the device's.
	case text
	/// The whole post in its language.
	case whole

	public var name: String {
		switch self {
		case .off: "Off"
		case .text: "Only the text"
		case .whole: "The whole post"
		}
	}

	/// The language to read a post in, as a BCP 47 code, or nil to use the
	/// device's: when off, untagged, or already the device's language.
	public func language(of tag: String?, device: String?) -> String? {
		guard self != .off, let tag, !tag.isEmpty else { return nil }
		let base = tag.split(separator: "-").first.map(String.init)?.lowercased()
		let deviceBase = device?.split(separator: "-").first.map(String.init)?.lowercased()
		return base == deviceBase ? nil : tag
	}
}

/// Invisible marks around the post's own words in a label, so the app can
/// tell them from the template's words after rendering. Labels with marks
/// must go through `segments` or `strip` before anyone hears them.
public enum PostLanguageMarks {
	static let start: Character = "\u{E000}"
	static let end: Character = "\u{E001}"

	static func mark(_ text: String, if marking: Bool) -> String {
		marking && !text.isEmpty ? "\(start)\(text)\(end)" : text
	}

	/// The label in pieces, each saying whether it's the post's own words.
	public static func segments(_ label: String) -> [(text: String, isPost: Bool)] {
		var result: [(text: String, isPost: Bool)] = []
		var current = ""
		var inPost = false
		for character in label {
			if character == start || character == end {
				if !current.isEmpty {
					result.append((current, inPost))
				}
				current = ""
				inPost = character == start
			} else {
				current.append(character)
			}
		}
		if !current.isEmpty {
			result.append((current, inPost))
		}
		return result
	}

	/// The label without marks.
	public static func strip(_ label: String) -> String {
		label.filter { $0 != start && $0 != end }
	}
}
