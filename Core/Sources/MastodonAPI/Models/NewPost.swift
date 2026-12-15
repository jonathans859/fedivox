/// A post to publish: `POST /api/v1/statuses`.
public struct NewPost: Sendable, Equatable {
	public var text: String
	public var inReplyToID: String?
	public var visibility: Visibility
	/// The content warning; empty for none.
	public var spoilerText: String
	/// ISO 639-1 code; nil lets the server use the account's default.
	public var language: String?

	public init(text: String, inReplyToID: String? = nil, visibility: Visibility = .public, spoilerText: String = "", language: String? = nil) {
		self.text = text
		self.inReplyToID = inReplyToID
		self.visibility = visibility
		self.spoilerText = spoilerText
		self.language = language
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
		return fields
	}
}
