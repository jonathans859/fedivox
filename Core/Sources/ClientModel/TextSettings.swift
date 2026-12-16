import MastodonAPI
/// The settings that change how posts read. Saving them (UserDefaults, with the
/// settings screen) comes later; raw values are stable keys for that.
public struct TextSettings: Sendable, Hashable, Codable {
	public var timeFormat: TimeFormat
	public var contentWarnings: ContentWarningDisplay
	public var emojiInNames: EmojiInNames
	public var order: TimelineOrder
	/// Your own names for people, read in place of theirs, by
	/// `Nicknames.key(for:)`.
	public var nicknames: [String: String]

	public init(
		timeFormat: TimeFormat = .relative,
		contentWarnings: ContentWarningDisplay = .warningOnly,
		emojiInNames: EmojiInNames = .remove,
		order: TimelineOrder = .newestFirst,
		nicknames: [String: String] = [:]
	) {
		self.timeFormat = timeFormat
		self.contentWarnings = contentWarnings
		self.emojiInNames = emojiInNames
		self.order = order
		self.nicknames = nicknames
	}

	public static let `default` = TextSettings()

	enum CodingKeys: String, CodingKey {
		case timeFormat, contentWarnings, emojiInNames, order, nicknames
	}

	/// A setting that's missing, or that a later version wrote and this one
	/// can't read, keeps its default; the others survive.
	public init(from decoder: any Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		let defaults = TextSettings()
		timeFormat = (try? container.decode(TimeFormat.self, forKey: .timeFormat)) ?? defaults.timeFormat
		contentWarnings = (try? container.decode(ContentWarningDisplay.self, forKey: .contentWarnings)) ?? defaults.contentWarnings
		emojiInNames = (try? container.decode(EmojiInNames.self, forKey: .emojiInNames)) ?? defaults.emojiInNames
		order = (try? container.decode(TimelineOrder.self, forKey: .order)) ?? defaults.order
		nicknames = (try? container.decode([String: String].self, forKey: .nicknames)) ?? [:]
	}

	/// Your nickname for them, if you gave one.
	public func nickname(for account: Account) -> String? {
		nicknames[Nicknames.key(for: account)]
	}
}

public enum Nicknames {
	/// "alice@example.social": the same for them whichever server shows
	/// them to you.
	public static func key(for account: Account) -> String {
		if account.acct.contains("@") {
			return account.acct.lowercased()
		}
		if let host = account.url?.host {
			return "\(account.username)@\(host)".lowercased()
		}
		return account.acct.lowercased()
	}

	/// Sets or clears (with blank text) a nickname; answers the new list.
	public static func setting(_ nickname: String, for account: Account, in nicknames: [String: String]) -> [String: String] {
		var changed = nicknames
		let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
		changed[key(for: account)] = trimmed.isEmpty ? nil : trimmed
		return changed
	}
}

public enum TimeFormat: String, Sendable, Hashable, Codable, CaseIterable {
	/// "4 minutes ago", then the date after a week.
	case relative
	/// The date and time, in the device's format.
	case absolute
}

/// What a post behind a content warning reads.
public enum ContentWarningDisplay: String, Sendable, Hashable, Codable, CaseIterable {
	/// Only the warning; the text is one action away.
	case warningOnly
	/// The warning, then the text.
	case warningAndText
	/// The text as if there were no warning.
	case textOnly
}

/// Custom emoji appear in names as `:shortcode:`, which VoiceOver spells out.
public enum EmojiInNames: String, Sendable, Hashable, Codable, CaseIterable {
	case remove
	/// `:blob_cat:` reads as "blob cat".
	case readAsWords
	case keep
}

public enum TimelineOrder: String, Sendable, Hashable, Codable, CaseIterable {
	case newestFirst
	case oldestFirst
}
