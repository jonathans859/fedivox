/// A post to publish: `POST /api/v1/statuses`.
public struct NewPost: Sendable, Equatable {
	public var text: String
	public var inReplyToID: String?
	public var visibility: Visibility
	/// The content warning; empty for none.
	public var spoilerText: String
	/// ISO 639-1 code; nil lets the server use the account's default.
	public var language: String?
	/// Uploaded media, in order.
	public var mediaIDs: [String]
	/// The post this one quotes (Mastodon 4.5 and later).
	public var quotedStatusID: String?
	/// A poll to attach. A post can't have both a poll and media.
	public var poll: NewPoll?

	public init(text: String, inReplyToID: String? = nil, visibility: Visibility = .public, spoilerText: String = "", language: String? = nil, mediaIDs: [String] = [], quotedStatusID: String? = nil, poll: NewPoll? = nil) {
		self.quotedStatusID = quotedStatusID
		self.poll = poll
		self.text = text
		self.inReplyToID = inReplyToID
		self.visibility = visibility
		self.spoilerText = spoilerText
		self.language = language
		self.mediaIDs = mediaIDs
	}

	var formFields: [(String, String)] {
		var fields = [("status", text), ("visibility", visibility.rawValue)]
		if let inReplyToID {
			fields.append(("in_reply_to_id", inReplyToID))
		}
		if !spoilerText.isEmpty {
			fields.append(("spoiler_text", spoilerText))
		}
		if let language {
			fields.append(("language", language))
		}
		for id in mediaIDs {
			fields.append(("media_ids[]", id))
		}
		if let quotedStatusID {
			fields.append(("quoted_status_id", quotedStatusID))
		}
		if let poll {
			fields += poll.options.map { ("poll[options][]", $0) }
			fields.append(("poll[expires_in]", String(poll.expiresIn)))
			fields.append(("poll[multiple]", poll.multiple ? "true" : "false"))
		}
		return fields
	}
}

/// A poll to publish with a post.
public struct NewPoll: Sendable, Equatable {
	public var options: [String]
	/// Seconds until it ends.
	public var expiresIn: Int
	/// Whether people can choose more than one option.
	public var multiple: Bool

	public init(options: [String], expiresIn: Int, multiple: Bool) {
		self.options = options
		self.expiresIn = expiresIn
		self.multiple = multiple
	}
}
