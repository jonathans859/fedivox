import Foundation

/// A WebSocket, given by the app (URLSession on Apple platforms) so this
/// package stays free of platform networking.
public protocol WebSocketConnection: Sendable {
	func send(_ text: String) async throws
	/// The next text message. Throws once the connection is closed.
	func receive() async throws -> String
	func close()
}

public protocol WebSocketTransport: Sendable {
	/// Opens a connection; the request carries the URL and headers.
	func connect(_ request: HTTPRequest) async throws -> any WebSocketConnection
}

/// A stream of live updates on the server's streaming connection. Several
/// share one connection: each is subscribed to with a message.
public enum StreamName: Hashable, Sendable {
	/// Your home timeline and notifications.
	case user
	/// Your direct messages, as conversations.
	case direct
	case local
	case federated
	case list(String)
	case hashtag(String)

	/// The subscribe or unsubscribe message for it.
	public func message(_ type: String) -> String {
		var fields = ["type": type]
		switch self {
		case .user: fields["stream"] = "user"
		case .direct: fields["stream"] = "direct"
		case .local: fields["stream"] = "public:local"
		case .federated: fields["stream"] = "public"
		case .list(let id):
			fields["stream"] = "list"
			fields["list"] = id
		case .hashtag(let tag):
			fields["stream"] = "hashtag"
			fields["tag"] = tag
		}
		let data = (try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])) ?? Data()
		return String(decoding: data, as: UTF8.self)
	}

	/// From the `stream` array an event carries: `["user"]`,
	/// `["list", "12"]`, `["hashtag", "swift"]`.
	init?(_ parts: [String]) {
		switch parts.first {
		case "user", "user:notification": self = .user
		case "direct": self = .direct
		case "public:local": self = .local
		case "public": self = .federated
		case "list" where parts.count > 1: self = .list(parts[1])
		case "hashtag" where parts.count > 1: self = .hashtag(parts[1].lowercased())
		default: return nil
		}
	}

	/// Whether an event tagged `other` belongs to this stream (hashtags
	/// compare without case).
	public func matches(_ other: StreamName) -> Bool {
		switch (self, other) {
		case (.hashtag(let a), .hashtag(let b)): a.lowercased() == b.lowercased()
		default: self == other
		}
	}
}

/// What happened, from one message on the streaming connection.
public enum StreamEvent: Sendable {
	/// A new post.
	case update(Status)
	/// A post was edited.
	case statusUpdate(Status)
	/// A post was deleted: its id.
	case delete(String)
	case notification(MastodonNotification)
	/// A direct message conversation changed.
	case conversation(Conversation)
}

public struct StreamMessage: Sendable {
	public var stream: StreamName?
	public var event: StreamEvent

	/// Reads one message: `{"stream": [...], "event": "update", "payload":
	/// "<JSON as a string>"}`. Nil for errors, events this app doesn't use,
	/// and anything that doesn't decode; one bad message mustn't stop the rest.
	public static func decode(_ text: String) -> StreamMessage? {
		guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
			let event = object["event"] as? String,
			let payload = object["payload"] as? String
		else { return nil }
		let stream = (object["stream"] as? [String]).flatMap(StreamName.init)
		let decoder = MastodonJSON.decoder()
		let data = Data(payload.utf8)
		let decoded: StreamEvent?
		switch event {
		case "update": decoded = (try? decoder.decode(Status.self, from: data)).map(StreamEvent.update)
		case "status.update": decoded = (try? decoder.decode(Status.self, from: data)).map(StreamEvent.statusUpdate)
		case "delete": decoded = payload.isEmpty ? nil : .delete(payload)
		case "notification": decoded = (try? decoder.decode(MastodonNotification.self, from: data)).map(StreamEvent.notification)
		case "conversation": decoded = (try? decoder.decode(Conversation.self, from: data)).map(StreamEvent.conversation)
		default: decoded = nil
		}
		return decoded.map { StreamMessage(stream: stream, event: $0) }
	}
}

extension MastodonClient {
	/// The request that opens the streaming connection, at the address the
	/// server gives (`configuration.urls.streaming`) or its own. Nil without
	/// a login, or for an address that isn't https or wss.
	public func streamingRequest(at base: URL?) -> HTTPRequest? {
		guard let accessToken, var components = URLComponents(url: base ?? instance, resolvingAgainstBaseURL: false) else { return nil }
		switch components.scheme?.lowercased() {
		case "wss", "https": components.scheme = "wss"
		default: return nil
		}
		components.path = components.path.trimmingSuffix("/") + "/api/v1/streaming"
		components.query = nil
		guard let url = components.url else { return nil }
		var headers: HTTPHeaders = ["Authorization": "Bearer \(accessToken)"]
		if let userAgent {
			headers["User-Agent"] = userAgent
		}
		return HTTPRequest(url: url, headers: headers)
	}
}

private extension String {
	func trimmingSuffix(_ suffix: String) -> String {
		var text = self
		while text.hasSuffix(suffix) {
			text.removeLast(suffix.count)
		}
		return text
	}
}
