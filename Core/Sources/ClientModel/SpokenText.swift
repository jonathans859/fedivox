import MastodonAPI
import Foundation

/// Where and when text is being read: the clock, and the device's locale and
/// time zone for dates and numbers. Words the app writes itself are English.
public struct TextEnvironment: Sendable {
	public var settings: TextSettings
	public var now: Date
	public var locale: Locale
	public var timeZone: TimeZone

	public init(settings: TextSettings = .default, now: Date = Date(), locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) {
		self.settings = settings
		self.now = now
		self.locale = locale
		self.timeZone = timeZone
	}
}

/// Small pieces of English for VoiceOver: times, durations, counts, names.
enum SpokenText {
	/// "1 minute", "3 minutes".
	static func count(_ value: Int, _ singular: String, _ plural: String? = nil) -> String {
		"\(value.formatted()) \(value == 1 ? singular : (plural ?? singular + "s"))"
	}

	/// "just now", "4 minutes ago", "3 hours ago", "2 days ago", then the date.
	///
	/// Our own rules rather than Foundation's relative styles, which round
	/// loosely ("next month" for 40 days) and differ between platforms.
	static func relativeTime(_ date: Date, in environment: TextEnvironment) -> String {
		let seconds = Int(environment.now.timeIntervalSince(date))
		switch seconds {
		case ..<60:
			return "just now"
		case ..<3600:
			return count(seconds / 60, "minute") + " ago"
		case ..<86_400:
			return count(seconds / 3600, "hour") + " ago"
		case ..<(7 * 86_400):
			return count(seconds / 86_400, "day") + " ago"
		default:
			return day(date, in: environment)
		}
	}

	/// "in 23 hours", "in 5 minutes": for a time that hasn't come yet.
	static func timeUntil(_ date: Date, in environment: TextEnvironment) -> String {
		let seconds = max(0, Int(date.timeIntervalSince(environment.now)))
		switch seconds {
		case ..<60: return "in less than a minute"
		case ..<3600: return "in " + count(seconds / 60, "minute")
		case ..<86_400: return "in " + count(seconds / 3600, "hour")
		default: return "in " + count(seconds / 86_400, "day")
		}
	}

	/// The date and time in the device's format.
	static func absoluteTime(_ date: Date, in environment: TextEnvironment) -> String {
		var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
		style.locale = environment.locale
		style.timeZone = environment.timeZone
		return date.formatted(style)
	}

	/// The day only, with the year when it isn't this year.
	static func day(_ date: Date, in environment: TextEnvironment) -> String {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = environment.timeZone
		var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
		if calendar.component(.year, from: date) != calendar.component(.year, from: environment.now) {
			style = style.year()
		}
		style.locale = environment.locale
		style.timeZone = environment.timeZone
		return date.formatted(style)
	}

	/// "1 hour 2 minutes", "1 minute 24 seconds", "45 seconds".
	static func duration(seconds: Double) -> String {
		let total = Int(seconds.rounded())
		let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
		var parts: [String] = []
		if hours > 0 { parts.append(count(hours, "hour")) }
		if minutes > 0 { parts.append(count(minutes, "minute")) }
		if rest > 0 && hours == 0 { parts.append(count(rest, "second")) }
		return parts.isEmpty ? "less than a second" : parts.joined(separator: " ")
	}

	/// Ends the text with a full stop unless it already ends a sentence, so
	/// VoiceOver doesn't run it into what follows.
	static func sentence(_ text: String) -> String {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard let last = trimmed.last else { return "" }
		return ".!?…:".contains(last) ? trimmed : trimmed + "."
	}

	/// A display name with custom emoji handled as the settings say. Falls back
	/// to the username when nothing is left.
	/// Their name as read: your nickname for them, else their display
	/// name with its emoji as set.
	static func name(of account: Account, settings: TextSettings) -> String {
		if let nickname = settings.nickname(for: account) {
			return nickname
		}
		return name(account.displayName, username: account.username, emoji: settings.emojiInNames)
	}

	static func name(_ displayName: String, username: String, emoji: EmojiInNames) -> String {
		var name = displayName
		switch emoji {
		case .keep:
			break
		case .remove:
			name = replacingShortcodes(in: name) { _ in "" }
		case .readAsWords:
			name = replacingShortcodes(in: name) { code in
				" " + code.replacingOccurrences(of: "_", with: " ") + " "
			}
		}
		let tidy = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
		return tidy.isEmpty ? username : tidy
	}

	/// Replaces every `:shortcode:`, by Mastodon's rule: two or more letters,
	/// digits or underscores, with no letter, digit or colon right outside the
	/// colons. So "10:30: soon" has none.
	static func replacingShortcodes(in text: String, with replacement: (String) -> String) -> String {
		let characters = Array(text)
		var result = ""
		var index = 0
		func isCode(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
		func isBoundary(_ position: Int) -> Bool {
			guard characters.indices.contains(position) else { return true }
			let c = characters[position]
			return !(c.isLetter || c.isNumber || c == ":")
		}
		while index < characters.count {
			if characters[index] == ":", isBoundary(index - 1) {
				var end = index + 1
				while end < characters.count, isCode(characters[end]) { end += 1 }
				if end < characters.count, characters[end] == ":", end - index - 1 >= 2, isBoundary(end + 1) {
					result += replacement(String(characters[(index + 1)..<end]))
					index = end + 1
					continue
				}
			}
			result.append(characters[index])
			index += 1
		}
		return result
	}
}
