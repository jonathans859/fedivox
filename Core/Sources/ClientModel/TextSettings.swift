/// The settings that change how posts read. Saving them (UserDefaults, with the
/// settings screen) comes later; raw values are stable keys for that.
public struct TextSettings: Sendable, Hashable, Codable {
	public var timeFormat: TimeFormat
	public var contentWarnings: ContentWarningDisplay
	public var emojiInNames: EmojiInNames
	public var order: TimelineOrder
	/// Marks the post's own words in labels, so the app can have VoiceOver
	/// read them in the post's language. Not saved: it follows
	/// `PostLanguageReading`.
	public var marksPostText = false

	enum CodingKeys: String, CodingKey {
		case timeFormat, contentWarnings, emojiInNames, order
	}

	public init(
		timeFormat: TimeFormat = .relative,
		contentWarnings: ContentWarningDisplay = .warningOnly,
		emojiInNames: EmojiInNames = .remove,
		order: TimelineOrder = .newestFirst
	) {
		self.timeFormat = timeFormat
		self.contentWarnings = contentWarnings
		self.emojiInNames = emojiInNames
		self.order = order
	}

	public static let `default` = TextSettings()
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
