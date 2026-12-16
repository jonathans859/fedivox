import Foundation
import MastodonAPI

/// WebSockets through URLSession, for live updates.
struct URLSessionWebSocketTransport: WebSocketTransport {
	func connect(_ request: HTTPRequest) async throws -> any WebSocketConnection {
		var urlRequest = URLRequest(url: request.url)
		for (name, value) in request.headers.all {
			urlRequest.setValue(value, forHTTPHeaderField: name)
		}
		let task = URLSession.shared.webSocketTask(with: urlRequest)
		task.resume()
		let connection = URLSessionWebSocketConnection(task: task)
		// Fails here, not on the first message, when the server refuses.
		try await connection.ping()
		connection.keepAlive()
		return connection
	}
}

/// One open WebSocket. A ping every 30 seconds notices a connection that
/// died without closing (a network change, a sleeping radio), so the app
/// reconnects instead of waiting forever.
final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
	private let task: URLSessionWebSocketTask
	private let lock = NSLock()
	private var pinger: Task<Void, Never>?

	init(task: URLSessionWebSocketTask) {
		self.task = task
	}

	func send(_ text: String) async throws {
		try await task.send(.string(text))
	}

	func receive() async throws -> String {
		while true {
			switch try await task.receive() {
			case .string(let text):
				return text
			case .data(let data):
				return String(decoding: data, as: UTF8.self)
			@unknown default:
				continue
			}
		}
	}

	func close() {
		lock.withLock {
			pinger?.cancel()
			pinger = nil
		}
		task.cancel(with: .goingAway, reason: nil)
	}

	func ping() async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
			task.sendPing { error in
				if let error {
					continuation.resume(throwing: error)
				} else {
					continuation.resume()
				}
			}
		}
	}

	func keepAlive() {
		let pinger = Task { [weak self] in
			while !Task.isCancelled {
				try? await Task.sleep(for: .seconds(30))
				guard let self, !Task.isCancelled else { return }
				do {
					try await self.ping()
				} catch {
					// Closing makes the waiting receive fail, which reconnects.
					self.close()
					return
				}
			}
		}
		lock.withLock { self.pinger = pinger }
	}
}
