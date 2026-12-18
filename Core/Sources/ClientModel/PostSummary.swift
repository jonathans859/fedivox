import Foundation
import MastodonAPI

/// What a post's row shows on screen. VoiceOver reads the template label
/// instead, so this is free to be compact.
public struct PostSummary: Sendable, Hashable {
	public var name: String
	/// "@alice@example.social".
	public var handle: String
	/// "now", "4m", "3h", "2d", then the day.
	public var time: String
	/// "Bob boosted", for boosts.
	public var booster: String?
	/// "Replying to @carol", for replies.
	public var replyTo: String?
	public var contentWarning: String?
	/// Whether the text shows only after opening the post.
	public var textHidden: Bool
	/// The text, with paragraphs separated by blank lines.
	public var text: String
	/// "2 images", "Video", or nil without attachments.
	public var attachments: String?
	public var hasPoll: Bool
	public var replies: Int
	public var boosts: Int
	public var favourites: Int
	public var picture: URL?
	/// The author's name, for the placeholder picture's initial.
	public var initial: String
	/// The links, mentions and hashtags in the text, each once, in order:
	/// what the row offers to open. The link to a quoted post stays in, even
	/// where `text` leaves it out, so the ranges point into the post's whole
	/// text and not into `text`.
	public var links: [PostText.Link]

	public init(status: Status, in environment: TextEnvironment) {
		let shown = status.displayed
		let settings = environment.settings
		name = SpokenText.name(of: shown.account, settings: settings)
		handle = "@" + shown.account.acct
		time = Self.shortTime(shown.createdAt, in: environment)
		if status.reblog != nil {
			booster = SpokenText.name(of: status.account, settings: settings) + " boosted"
		}
		if let accountID = shown.inReplyToAccountID, accountID != shown.account.id,
			let mention = shown.mentions.first(where: { $0.id == accountID }) {
			replyTo = "Replying to @\(mention.username)"
		}
		let warning = shown.spoilerText.trimmingCharacters(in: .whitespacesAndNewlines)
		contentWarning = warning.isEmpty || settings.contentWarnings == .textOnly ? nil : warning
		textHidden = !warning.isEmpty && settings.contentWarnings == .warningOnly
		let showsQuote = shown.quote?.quotedStatus != nil
		let body = PostText(html: shown.content, mentions: shown.mentions, hidingQuoteFallback: showsQuote)
		text = body.text
		let whole = showsQuote ? PostText(html: shown.content, mentions: shown.mentions) : body
		var seen: Set<String> = []
		links = whole.links.filter { $0.url != nil && seen.insert($0.title.lowercased()).inserted }
		attachments = Self.attachments(shown.mediaAttachments)
		hasPoll = shown.poll != nil
		replies = shown.repliesCount
		boosts = shown.reblogsCount
		favourites = shown.favouritesCount
		picture = shown.account.pictureURL
		initial = name.first.map { String($0).uppercased() } ?? "?"
	}

	static func shortTime(_ date: Date, in environment: TextEnvironment) -> String {
		let seconds = environment.now.timeIntervalSince(date)
		switch seconds {
		case ..<60: return "now"
		case ..<3600: return "\(Int(seconds / 60))m"
		case ..<86_400: return "\(Int(seconds / 3600))h"
		case ..<(7 * 86_400): return "\(Int(seconds / 86_400))d"
		default: return SpokenText.day(date, in: environment)
		}
	}

	static func attachments(_ media: [MediaAttachment]) -> String? {
		guard let first = media.first else { return nil }
		let allSame = media.allSatisfy { $0.type == first.type }
		let kind: (String, String)
		switch first.type {
		case .image where allSame: kind = ("Image", "images")
		case .video where allSame: kind = ("Video", "videos")
		case .gifv where allSame: kind = ("GIF", "GIFs")
		case .audio where allSame: kind = ("Audio", "audio files")
		default: kind = ("Attachment", "attachments")
		}
		return media.count == 1 ? kind.0 : "\(media.count) \(kind.1)"
	}
}
