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

	public init(text: String, inReplyToID: String? = nil, visibility: Visibility = .public, spoilerText: String = "", language: String? = nil, mediaIDs: [String] = [], quotedStatusID: String? = nil) {
		self.quotedStatusID = quotedStatusID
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
		return fields
	}
}
