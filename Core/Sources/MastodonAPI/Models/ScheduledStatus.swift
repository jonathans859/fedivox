import Foundation

/// A post waiting to be published at `scheduledAt`.
public struct ScheduledStatus: Codable, Hashable, Sendable, Identifiable {
	public var id: String
	public var scheduledAt: Date
	public var params: Params
	public var mediaAttachments: [MediaAttachment]?

	/// What it will post. Everything is optional: servers differ in what
	/// they echo back.
	public struct Params: Codable, Hashable, Sendable {
		public var text: String?
		public var visibility: Visibility?
		public var spoilerText: String?
		public var inReplyToID: String?

		enum CodingKeys: String, CodingKey {
			case text, visibility, spoilerText
			case inReplyToID = "inReplyToId"
		}

		public init(text: String? = nil, visibility: Visibility? = nil, spoilerText: String? = nil, inReplyToID: String? = nil) {
			self.text = text
			self.visibility = visibility
			self.spoilerText = spoilerText
			self.inReplyToID = inReplyToID
		}
	}

	public init(id: String, scheduledAt: Date, params: Params, mediaAttachments: [MediaAttachment]? = nil) {
		self.id = id
		self.scheduledAt = scheduledAt
		self.params = params
		self.mediaAttachments = mediaAttachments
	}
}

extension MastodonClient {
	/// Publishes a post later. The server wants at least five minutes'
	/// notice and answers with the scheduled post, not a status.
	public func schedule(_ post: NewPost, at date: Date, idempotencyKey: String) async throws -> ScheduledStatus {
		try await postForm("/api/v1/statuses", fields: post.formFields + [("scheduled_at", Self.timestamp(date))], headers: ["Idempotency-Key": idempotencyKey])
	}

	public func scheduledStatuses() async throws -> [ScheduledStatus] {
		try await get("/api/v1/scheduled_statuses", query: [URLQueryItem(name: "limit", value: "40")])
	}

	public func reschedule(id: String, at date: Date) async throws -> ScheduledStatus {
		try await postForm("/api/v1/scheduled_statuses/\(Self.pathComponent(id))", fields: [("scheduled_at", Self.timestamp(date))], method: .put)
	}

	public func cancelScheduled(id: String) async throws {
		let _: EmptyResponse = try await postForm("/api/v1/scheduled_statuses/\(Self.pathComponent(id))", fields: [], method: .delete)
	}

	/// "2026-12-17T09:00:00Z".
	static func timestamp(_ date: Date) -> String {
		date.formatted(.iso8601)
	}
}
