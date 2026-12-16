import Foundation
import MastodonAPI

/// A name templates can use, with what it holds, for the template editor's list.
public struct TemplateVariable: Sendable, Hashable {
	public let name: String
	public let summary: String
	/// Text the template builder puts before or after the field when it's
	/// added. True/false fields need some, since they insert no text of their own.
	public let suggestedBefore: String
	public let suggestedAfter: String

	init(name: String, summary: String, before: String = "", after: String = "") {
		self.name = name
		self.summary = summary
		self.suggestedBefore = before
		self.suggestedAfter = after
	}

	/// The field as a builder part, with its suggested text.
	public var part: TemplatePart {
		.field(name, before: suggestedBefore, after: suggestedAfter)
	}
}

/// Builds the values templates read for a post or a notification.
public enum PostVariables {
	/// Every name a post template can use.
	public static let catalog: [TemplateVariable] = [
		.init(name: "author", summary: "The author's display name."),
		.init(name: "handle", summary: "The author's handle, like alice@example.social."),
		.init(name: "text", summary: "The post's text. Empty when a content warning hides it."),
		.init(name: "content_warning", summary: "The content warning, if there is one.", before: "Content warning:"),
		.init(name: "text_hidden", summary: "True when a content warning hides the text.", before: "text hidden"),
		.init(name: "time", summary: "When it was posted, in the format chosen in settings."),
		.init(name: "relative_time", summary: "When it was posted, like 4 minutes ago."),
		.init(name: "absolute_time", summary: "The date and time it was posted."),
		.init(name: "visibility", summary: "Unlisted, followers only or mentioned people only. Empty for public posts."),
		.init(name: "replies", summary: "Number of replies, like 3 replies. Empty when there are none."),
		.init(name: "boosts", summary: "Number of boosts, like 3 boosts. Empty when there are none."),
		.init(name: "favourites", summary: "Number of favourites, like 3 favourites. Empty when there are none."),
		.init(name: "quotes", summary: "Number of quotes, like 3 quotes. Empty when there are none."),
		.init(name: "media", summary: "The attachments, with their descriptions."),
		.init(name: "media_count", summary: "Number of attachments, like 2 attachments. Empty when there are none."),
		.init(name: "sensitive", summary: "True when the media is marked sensitive.", before: "sensitive media"),
		.init(name: "poll", summary: "The poll, its options and results."),
		.init(name: "card", summary: "The link preview's title and site."),
		.init(name: "quote_author", summary: "Who wrote the quoted post.", before: "Quoting", after: ":"),
		.init(name: "quote_text", summary: "The quoted post's text."),
		.init(name: "quote_status", summary: "Why a quoted post can't be shown, if it can't."),
		.init(name: "booster", summary: "Who boosted it, for boosts.", after: "boosted"),
		.init(name: "reply_to", summary: "Who it replies to, when that's known.", before: "replying to"),
		.init(name: "is_reply", summary: "True for replies.", before: "reply"),
		.init(name: "edited", summary: "True when the post was edited.", before: "edited"),
		.init(name: "language", summary: "The language code, like en."),
		.init(name: "favourited", summary: "True when you favourited it.", before: "favourited by you"),
		.init(name: "boosted", summary: "True when you boosted it.", before: "boosted by you"),
		.init(name: "bookmarked", summary: "True when you bookmarked it.", before: "bookmarked"),
	]

	/// The names a notification template adds to the post's.
	public static let notificationCatalog: [TemplateVariable] = [
		.init(name: "actor", summary: "Who did it: followed, favourited, mentioned and so on."),
		.init(name: "actor_handle", summary: "Their handle."),
		.init(name: "action", summary: "What they did, like favourited your post."),
	]

	/// Values for a post. For a boost, pass the boost itself: the boosted post
	/// is read, and `booster` says who boosted it.
	public static func values(for status: Status, in environment: TextEnvironment) -> [String: TemplateValue] {
		let shown = status.displayed
		let settings = environment.settings
		var values: [String: TemplateValue] = [:]

		values["author"] = .text(SpokenText.name(shown.account.displayName, username: shown.account.username, emoji: settings.emojiInNames))
		values["handle"] = .text(shown.account.acct)

		let showsQuote = shown.quote?.quotedStatus != nil
		let text = PostText(html: shown.content, mentions: shown.mentions, hidingQuoteFallback: showsQuote).text
		let warning = shown.spoilerText.trimmingCharacters(in: .whitespacesAndNewlines)
		let hidden = !warning.isEmpty && settings.contentWarnings == .warningOnly
		values["content_warning"] = .text(PostLanguageMarks.mark(settings.contentWarnings == .textOnly ? "" : warning, if: settings.marksPostText))
		values["text"] = .text(PostLanguageMarks.mark(hidden ? "" : text, if: settings.marksPostText))
		values["text_hidden"] = .flag(hidden)

		let relative = SpokenText.relativeTime(shown.createdAt, in: environment)
		let absolute = SpokenText.absoluteTime(shown.createdAt, in: environment)
		values["relative_time"] = .text(relative)
		values["absolute_time"] = .text(absolute)
		values["time"] = .text(settings.timeFormat == .relative ? relative : absolute)
		values["visibility"] = .text(visibility(shown.visibility))

		values["replies"] = .text(countText(shown.repliesCount, "reply", "replies"))
		values["boosts"] = .text(countText(shown.reblogsCount, "boost"))
		values["favourites"] = .text(countText(shown.favouritesCount, "favourite"))
		values["quotes"] = .text(countText(shown.quotesCount ?? 0, "quote"))

		values["media"] = .text(hidden ? "" : media(shown.mediaAttachments))
		values["media_count"] = .text(countText(shown.mediaAttachments.count, "attachment"))
		values["sensitive"] = .flag(shown.sensitive && !shown.mediaAttachments.isEmpty)
		values["poll"] = .text(hidden ? "" : shown.poll.map { poll($0, in: environment) } ?? "")
		values["card"] = .text(hidden ? "" : shown.card.map(card) ?? "")

		if let quote = shown.quote {
			if let quoted = quote.quotedStatus?.value {
				values["quote_author"] = .text(SpokenText.name(quoted.account.displayName, username: quoted.account.username, emoji: settings.emojiInNames))
				values["quote_text"] = .text(PostText(html: quoted.content, mentions: quoted.mentions).text)
			} else {
				values["quote_status"] = .text(quoteStatus(quote.state))
			}
		}

		if status.reblog != nil {
			values["booster"] = .text(SpokenText.name(status.account.displayName, username: status.account.username, emoji: settings.emojiInNames))
		}
		values["is_reply"] = .flag(shown.inReplyToID != nil)
		if let accountID = shown.inReplyToAccountID {
			if accountID == shown.account.id {
				values["reply_to"] = .text("themselves")
			} else if let mention = shown.mentions.first(where: { $0.id == accountID }) {
				values["reply_to"] = .text(mention.acct)
			}
		}
		values["edited"] = .flag(shown.editedAt != nil)
		values["language"] = .text(shown.language ?? "")
		values["favourited"] = .flag(shown.favourited ?? false)
		values["boosted"] = .flag(shown.reblogged ?? false)
		values["bookmarked"] = .flag(shown.bookmarked ?? false)
		return values
	}

	/// Values for a notification: the post's, when there is one, plus who did
	/// what.
	public static func values(for notification: MastodonNotification, in environment: TextEnvironment) -> [String: TemplateValue] {
		var values: [String: TemplateValue] = notification.status.map { Self.values(for: $0, in: environment) } ?? [:]
		let actor = notification.account
		values["actor"] = .text(SpokenText.name(actor.displayName, username: actor.username, emoji: environment.settings.emojiInNames))
		values["actor_handle"] = .text(actor.acct)
		values["action"] = .text(action(notification.type))
		// The notification's time, not the post's: a favourite today of a post
		// from last year happened today.
		let relative = SpokenText.relativeTime(notification.createdAt, in: environment)
		let absolute = SpokenText.absoluteTime(notification.createdAt, in: environment)
		values["relative_time"] = .text(relative)
		values["absolute_time"] = .text(absolute)
		values["time"] = .text(environment.settings.timeFormat == .relative ? relative : absolute)
		return values
	}

	// MARK: Pieces

	/// "3 replies", or nothing for none, so it reads and checks naturally.
	static func countText(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
		count > 0 ? SpokenText.count(count, singular, plural) : ""
	}

	static func visibility(_ visibility: Visibility) -> String {
		switch visibility {
		case .public: ""
		case .unlisted: "unlisted"
		case .private: "followers only"
		case .direct: "mentioned people only"
		default: visibility.rawValue
		}
	}

	/// "Image: A cat on a sofa. Video, 1 minute 24 seconds, no description."
	static func media(_ attachments: [MediaAttachment]) -> String {
		attachments.map { attachment in
			var label: String
			switch attachment.type {
			case .image: label = "Image"
			case .gifv: label = "GIF"
			case .video: label = "Video"
			case .audio: label = "Audio"
			default: label = "Attachment"
			}
			if attachment.type == .video || attachment.type == .audio, let duration = attachment.meta?.original?.duration, duration > 0 {
				label += ", " + SpokenText.duration(seconds: duration)
			}
			let description = attachment.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			return description.isEmpty ? label + ", no description." : label + ": " + SpokenText.sentence(description)
		}
		.joined(separator: " ")
	}

	/// "Poll: Yes, 70%; No, 30%. 10 votes, ends in 23 hours. You voted for Yes."
	static func poll(_ poll: Poll, in environment: TextEnvironment) -> String {
		var text = (poll.multiple ? "Poll, choose any: " : "Poll: ") + pollOptions(poll).joined(separator: "; ") + "."
		text += " " + pollState(poll, in: environment) + "."
		let chosen = pollOwnVotes(poll)
		if !chosen.isEmpty {
			text += " You voted for " + chosen.formatted(.list(type: .and).locale(Locale(identifier: "en"))) + "."
		}
		return text
	}

	/// Each option with its share of the votes, like "Yes, 70%", or just its
	/// title while results are hidden.
	static func pollOptions(_ poll: Poll) -> [String] {
		let total = poll.multiple ? (poll.votersCount ?? poll.votesCount) : poll.votesCount
		return poll.options.map { option in
			guard let votes = option.votesCount, total > 0 else { return option.title }
			let percent = Int((Double(votes) / Double(total) * 100).rounded())
			return "\(option.title), \(percent)%"
		}
	}

	/// "10 people, ends in 23 hours", "4 votes, closed".
	static func pollState(_ poll: Poll, in environment: TextEnvironment) -> String {
		let people = poll.votersCount ?? poll.votesCount
		let state: String
		if poll.expired {
			state = "closed"
		} else if let end = poll.expiresAt {
			state = "ends " + SpokenText.timeUntil(end, in: environment)
		} else {
			state = "open"
		}
		return SpokenText.count(people, poll.votersCount != nil ? "person" : "vote", poll.votersCount != nil ? "people" : nil) + ", " + state
	}

	/// The titles of the options you chose.
	static func pollOwnVotes(_ poll: Poll) -> [String] {
		(poll.ownVotes ?? []).compactMap { poll.options.indices.contains($0) ? poll.options[$0].title : nil }
	}

	/// "Link: Timeline tour, Video Example."
	static func card(_ card: PreviewCard) -> String {
		let title = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !title.isEmpty else { return "" }
		let site = card.providerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		return "Link: " + SpokenText.sentence(site.isEmpty ? title : "\(title), \(site)")
	}

	static func quoteStatus(_ state: Quote.State) -> String {
		switch state {
		case .pending: "The quoted post is waiting for its author's approval."
		case .rejected, .revoked: "The quoted post's author doesn't allow this quote."
		case .deleted: "The quoted post was deleted."
		default: "The quoted post can't be shown."
		}
	}

	static func action(_ kind: MastodonNotification.Kind) -> String {
		switch kind {
		case .mention: "mentioned you"
		case .status: "posted"
		case .reblog: "boosted your post"
		case .follow: "followed you"
		case .followRequest: "asked to follow you"
		case .favourite: "favourited your post"
		case .poll: "ended a poll"
		case .update: "edited a post"
		case .quote: "quoted your post"
		case .quotedUpdate: "edited a post that quotes you"
		case .adminSignUp: "signed up"
		case .adminReport: "filed a report"
		case .severedRelationships: "is no longer connected to you"
		case .moderationWarning: "sent you a moderation warning"
		default: "sent a notification"
		}
	}
}
