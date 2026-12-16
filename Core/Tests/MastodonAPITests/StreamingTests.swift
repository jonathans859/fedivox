import Foundation
import TestFixtures
import Testing
@testable import MastodonAPI

@Suite struct StreamingTests {
	/// A frame as the server sends it: the payload is JSON inside a string.
	private func frame(_ event: String, stream: [String], payload: String) throws -> String {
		let data = try JSONSerialization.data(withJSONObject: ["stream": stream, "event": event, "payload": payload])
		return String(decoding: data, as: UTF8.self)
	}

	private func fixture(_ name: String) throws -> String {
		String(decoding: try TestFixtures.data(name), as: UTF8.self)
	}

	@Test func readsANewPost() throws {
		let message = try #require(StreamMessage.decode(try frame("update", stream: ["user"], payload: try fixture("status"))))
		#expect(message.stream == .user)
		guard case .update(let status) = message.event else {
			Issue.record("Not an update")
			return
		}
		#expect(!status.id.isEmpty)
	}

	@Test func readsADeletionAndAnEdit() throws {
		let deleted = try #require(StreamMessage.decode(try frame("delete", stream: ["public:local"], payload: "1234")))
		#expect(deleted.stream == .local)
		guard case .delete("1234") = deleted.event else {
			Issue.record("Not a deletion")
			return
		}
		let edited = try #require(StreamMessage.decode(try frame("status.update", stream: ["hashtag", "Swift"], payload: try fixture("status"))))
		#expect(edited.stream == .hashtag("swift"))
		guard case .statusUpdate = edited.event else {
			Issue.record("Not an edit")
			return
		}
	}

	@Test func readsANotification() throws {
		let list = try JSONSerialization.jsonObject(with: TestFixtures.data("notifications")) as? [Any] ?? []
		let one = String(decoding: try JSONSerialization.data(withJSONObject: list[0]), as: UTF8.self)
		let message = try #require(StreamMessage.decode(try frame("notification", stream: ["user:notification"], payload: one)))
		#expect(message.stream == .user)
		guard case .notification(let notification) = message.event else {
			Issue.record("Not a notification")
			return
		}
		#expect(notification.type == .mention)
	}

	@Test func skipsErrorsAndUnknownEvents() throws {
		#expect(StreamMessage.decode(#"{"error":"Unknown stream type","status":400}"#) == nil)
		#expect(StreamMessage.decode(try frame("announcement", stream: ["user"], payload: "{}")) == nil)
		#expect(StreamMessage.decode(try frame("update", stream: ["user"], payload: "not json")) == nil)
		#expect(StreamMessage.decode("garbage") == nil)
	}

	@Test func namesStreamsForSubscribing() throws {
		func fields(_ name: StreamName) throws -> [String: String] {
			try JSONSerialization.jsonObject(with: Data(name.message("subscribe").utf8)) as? [String: String] ?? [:]
		}
		#expect(try fields(.user) == ["type": "subscribe", "stream": "user"])
		#expect(try fields(.local) == ["type": "subscribe", "stream": "public:local"])
		#expect(try fields(.federated) == ["type": "subscribe", "stream": "public"])
		#expect(try fields(.list("12")) == ["type": "subscribe", "stream": "list", "list": "12"])
		#expect(try fields(.hashtag("swift")) == ["type": "subscribe", "stream": "hashtag", "tag": "swift"])
		#expect(StreamName.hashtag("Swift").matches(.hashtag("swift")))
	}

	@Test func connectsWhereTheServerSays() throws {
		let client = MastodonClient(instance: URL(string: "https://example.social")!, accessToken: "secret", userAgent: "Test/1", transport: FakeTransport())
		let request = try #require(client.streamingRequest(at: URL(string: "wss://streaming.example.social")))
		#expect(request.url.absoluteString == "wss://streaming.example.social/api/v1/streaming")
		#expect(request.headers["Authorization"] == "Bearer secret")
		#expect(request.headers["User-Agent"] == "Test/1")
		// Without an address from the server: its own, over wss.
		#expect(client.streamingRequest(at: nil)?.url.absoluteString == "wss://example.social/api/v1/streaming")
		// Never the login over an unencrypted connection.
		#expect(client.streamingRequest(at: URL(string: "ws://example.social")) == nil)
		let anonymous = MastodonClient(instance: URL(string: "https://example.social")!, transport: FakeTransport())
		#expect(anonymous.streamingRequest(at: nil) == nil)
	}

	@Test func readsTheStreamingAddress() throws {
		let instance = try MastodonJSON.decoder().decode(Instance.self, from: TestFixtures.data("instance"))
		#expect(instance.configuration?.urls?.streaming?.absoluteString == "wss://example.social")
	}
}
