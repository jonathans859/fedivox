import Foundation
import MastodonAPI

/// A WebSocket for tests: records what's sent, and receives what the test
/// pushes until it's dropped.
public actor FakeWebSocket: WebSocketConnection {
	public struct Closed: Error {}

	public private(set) var sent: [String] = []
	public private(set) var isClosed = false
	private var inbox: [String] = []
	private var waiting: CheckedContinuation<String, any Error>?

	public init() {}

	public func send(_ text: String) async throws {
		guard !isClosed else { throw Closed() }
		sent.append(text)
	}

	public func receive() async throws -> String {
		if !inbox.isEmpty {
			return inbox.removeFirst()
		}
		guard !isClosed else { throw Closed() }
		return try await withCheckedThrowingContinuation { waiting = $0 }
	}

	public nonisolated func close() {
		Task { await drop() }
	}

	/// A message from the server.
	public func push(_ text: String) {
		if let waiting {
			self.waiting = nil
			waiting.resume(returning: text)
		} else {
			inbox.append(text)
		}
	}

	/// The connection breaks.
	public func drop() {
		isClosed = true
		waiting?.resume(throwing: Closed())
		waiting = nil
	}
}
