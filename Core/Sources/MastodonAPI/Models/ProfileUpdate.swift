import Foundation

/// A new version of the signed-in account's profile: the texts as typed.
/// Pictures aren't part of it.
public struct ProfileUpdate: Sendable, Hashable {
	public var displayName: String
	/// The bio, plain text. The server turns links, mentions and hashtags
	/// into links.
	public var note: String
	public var fields: [Field]
	/// Follow requests need approval.
	public var locked: Bool
	public var bot: Bool
	/// Suggested to others and listed in the directory.
	public var discoverable: Bool
	/// A new profile picture, or nil to keep it.
	public var avatar: FileUpload?
	/// A new header image, or nil to keep it.
	public var header: FileUpload?
	/// The profile picture's description; nil leaves it alone. Servers
	/// without descriptions ignore it.
	public var avatarDescription: String?
	public var headerDescription: String?

	public struct Field: Sendable, Hashable {
		public var name: String
		public var value: String

		public init(name: String, value: String) {
			self.name = name
			self.value = value
		}
	}

	public init(
		displayName: String,
		note: String,
		fields: [Field],
		locked: Bool,
		bot: Bool,
		discoverable: Bool,
		avatar: FileUpload? = nil,
		header: FileUpload? = nil,
		avatarDescription: String? = nil,
		headerDescription: String? = nil
	) {
		self.displayName = displayName
		self.note = note
		self.fields = fields
		self.locked = locked
		self.bot = bot
		self.discoverable = discoverable
		self.avatar = avatar
		self.header = header
		self.avatarDescription = avatarDescription
		self.headerDescription = headerDescription
	}

	/// The pictures, as multipart files.
	var files: [(name: String, file: FileUpload)] {
		var files: [(name: String, file: FileUpload)] = []
		if let avatar { files.append((name: "avatar", file: avatar)) }
		if let header { files.append((name: "header", file: header)) }
		return files
	}

	/// The form `update_credentials` takes. The fields sent replace all of
	/// them; with none left, one empty field still has to be sent, or the
	/// server keeps the old ones.
	var formFields: [(String, String)] {
		var form: [(String, String)] = [
			("display_name", displayName),
			("note", note),
			("locked", locked ? "true" : "false"),
			("bot", bot ? "true" : "false"),
			("discoverable", discoverable ? "true" : "false"),
		]
		let sent = fields.isEmpty ? [Field(name: "", value: "")] : fields
		for (index, field) in sent.enumerated() {
			form.append(("fields_attributes[\(index)][name]", field.name))
			form.append(("fields_attributes[\(index)][value]", field.value))
		}
		if let avatarDescription { form.append(("avatar_description", avatarDescription)) }
		if let headerDescription { form.append(("header_description", headerDescription)) }
		return form
	}
}
