import Foundation

/// A server, from `GET /api/v2/instance`.
///
/// Most fields are optional: other server software (GoToSocial, Akkoma, ...)
/// implements this endpoint with fewer of them.
public struct Instance: Codable, Hashable, Sendable {
	public var domain: String
	public var title: String
	public var version: String
	public var description: String?
	public var languages: [String]?
	public var thumbnail: Thumbnail?
	public var usage: Usage?
	public var registrations: Registrations?
	public var configuration: Configuration?
	public var rules: [Rule]?
	public var apiVersions: APIVersions?

	public struct Thumbnail: Codable, Hashable, Sendable {
		@LenientURL public var url: URL?
		public var description: String?
	}

	public struct Usage: Codable, Hashable, Sendable {
		public var users: Users?

		public struct Users: Codable, Hashable, Sendable {
			public var activeMonth: Int?
		}
	}

	public struct Registrations: Codable, Hashable, Sendable {
		public var enabled: Bool
		public var approvalRequired: Bool?
	}

	public struct Rule: Codable, Hashable, Sendable, Identifiable {
		public var id: String
		public var text: String
		public var hint: String?
	}

	/// Which Mastodon API version the server speaks, for feature checks.
	public struct APIVersions: Codable, Hashable, Sendable {
		public var mastodon: Int?
	}

	public struct Configuration: Codable, Hashable, Sendable {
		public var accounts: Accounts?
		public var statuses: Statuses?
		public var mediaAttachments: MediaAttachments?
		public var polls: Polls?
		public var translation: Translation?
		public var urls: URLs?

		public struct URLs: Codable, Hashable, Sendable {
			/// Where live updates come from (`wss://…`), which can be
			/// another host than the server's own.
			@LenientURL public var streaming: URL?
		}

		public struct Accounts: Codable, Hashable, Sendable {
			public var maxDisplayNameLength: Int?
			public var maxNoteLength: Int?
			public var maxProfileFields: Int?
		}

		public struct Statuses: Codable, Hashable, Sendable {
			public var maxCharacters: Int?
			public var maxMediaAttachments: Int?
			/// Every link counts as this many characters, whatever its length.
			public var charactersReservedPerURL: Int?

			enum CodingKeys: String, CodingKey {
				case maxCharacters, maxMediaAttachments
				case charactersReservedPerURL = "charactersReservedPerUrl"
			}
		}

		public struct MediaAttachments: Codable, Hashable, Sendable {
			public var supportedMimeTypes: [String]?
			/// Bytes.
			public var imageSizeLimit: Int?
			/// Bytes.
			public var videoSizeLimit: Int?
			/// Maximum alt text length in characters.
			public var descriptionLimit: Int?
		}

		public struct Polls: Codable, Hashable, Sendable {
			public var maxOptions: Int?
			public var maxCharactersPerOption: Int?
			/// Seconds.
			public var minExpiration: Int?
			/// Seconds.
			public var maxExpiration: Int?
		}

		public struct Translation: Codable, Hashable, Sendable {
			public var enabled: Bool
		}
	}
}
