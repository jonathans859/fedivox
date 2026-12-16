import Foundation
import MastodonAPI

/// The @mention or #hashtag being typed at the cursor.
public struct ComposeToken: Equatable, Sendable {
	public enum Kind: Sendable, Equatable {
		case mention
		case hashtag
	}

	public var kind: Kind
	/// The whole word, in characters from the start of the text, including
	/// any part after the cursor, so picking a suggestion replaces all of it.
	public var start: Int
	public var end: Int
	/// Without the `@` or `#`.
	public var query: String

	/// The token the cursor (a character offset) is in, if any: a word that
	/// starts with `@` or `#` after a space, an opening bracket or quote, or
	/// the start of the text.
	public static func at(_ cursor: Int, in text: String) -> ComposeToken? {
		let characters = Array(text)
		guard cursor > 0, cursor <= characters.count else { return nil }
		var start = cursor
		while start > 0, !isBoundary(characters[start - 1]) {
			start -= 1
		}
		var end = cursor
		while end < characters.count, !isBoundary(characters[end]) {
			end += 1
		}
		guard end - start >= 2 else { return nil }
		let rest = String(characters[(start + 1)..<end])
		switch characters[start] {
		case "@" where isHandle(rest):
			return ComposeToken(kind: .mention, start: start, end: end, query: rest)
		case "#" where rest.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }):
			return ComposeToken(kind: .hashtag, start: start, end: end, query: rest)
		default:
			return nil
		}
	}

	private static func isBoundary(_ character: Character) -> Bool {
		character.isWhitespace || "([{\"'“‘".contains(character)
	}

	/// `alice` or `alice@example.social`, being typed.
	private static func isHandle(_ text: String) -> Bool {
		let parts = text.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
		guard let user = parts.first, !user.isEmpty, user.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
			return false
		}
		guard parts.count == 2 else { return true }
		return parts[1].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
	}
}

/// Someone or a hashtag to put in place of what's being typed.
public struct ComposeSuggestion: Identifiable, Equatable, Sendable {
	/// What goes into the text: `@alice@example.social`, `#swift`.
	public var insertion: String
	/// What VoiceOver reads: "Alice, @alice@example.social".
	public var label: String

	public var id: String { insertion }

	public init(insertion: String, label: String) {
		self.insertion = insertion
		self.label = label
	}

	public init(account: Account, settings: TextSettings = .default) {
		let name = SpokenText.name(account.displayName, username: account.username, emoji: settings.emojiInNames)
		self.init(insertion: "@" + account.acct, label: "\(name), @\(account.acct)")
	}

	public init(tag: Tag) {
		self.init(insertion: "#" + tag.name, label: "#" + tag.name)
	}
}
