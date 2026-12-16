import Foundation
import MastodonAPI
import Observation

/// One streaming connection per account, shared by everything on screen
/// that wants live updates. Each listener asks for a stream; the connection
/// subscribes to the streams someone listens to, and reconnects by itself,
/// waiting longer after each failure. After any time without a connection,
/// listeners hear `missedEvents`, so they catch up with a refresh.
@MainActor
@Observable
public final class LiveUpdates {
	public enum Signal: Sendable {
		case event(StreamEvent)
		/// The connection was down for a while: load what may have been missed.
		case missedEvents
	}

	public enum State: Equatable, Sendable {
		case off
		case connecting
		case live
		/// Down; trying again shortly.
		case waiting
	}

	public private(set) var state = State.off

	private let connect: @Sendable () async throws -> any WebSocketConnection
	private let retryDelays: [Duration]
	@ObservationIgnored private var listeners: [UUID: (stream: StreamName, continuation: AsyncStream<Signal>.Continuation)] = [:]
	@ObservationIgnored private var connection: (any WebSocketConnection)?
	@ObservationIgnored private var runTask: Task<Void, Never>?
	/// Whether a connection has ever been live: the first one misses nothing,
	/// since every listener loaded from the server just before.
	@ObservationIgnored private var hasBeenLive = false

	/// - Parameter connect: Opens the streaming connection.
	public init(
		retryDelays: [Duration] = [.seconds(2), .seconds(5), .seconds(10), .seconds(30), .seconds(60)],
		connect: @escaping @Sendable () async throws -> any WebSocketConnection
	) {
		self.retryDelays = retryDelays.isEmpty ? [.seconds(5)] : retryDelays
		self.connect = connect
	}

	/// Connects at the address the server gives for streaming, asked once.
	public convenience init(client: MastodonClient, transport: any WebSocketTransport) {
		let base = StreamingBase(client: client)
		self.init {
			guard let request = client.streamingRequest(at: await base.url()) else {
				throw MastodonError.unauthorized
			}
			return try await transport.connect(request)
		}
	}

	/// What happens on a stream, until the caller stops listening (its task
	/// ends or is cancelled).
	public func signals(for stream: StreamName) -> AsyncStream<Signal> {
		let id = UUID()
		let (signals, continuation) = AsyncStream<Signal>.makeStream(bufferingPolicy: .bufferingNewest(200))
		let isNew = !listeners.values.contains { $0.stream == stream }
		listeners[id] = (stream, continuation)
		continuation.onTermination = { [weak self] _ in
			Task { @MainActor in self?.stopListening(id) }
		}
		if isNew, let connection {
			Task { try? await connection.send(stream.message("subscribe")) }
		}
		return signals
	}

	/// Connects, and keeps connecting until `stop()`.
	public func start() {
		guard runTask == nil else { return }
		runTask = Task { await run() }
	}

	/// Disconnects, for the background or when live updates are turned off.
	public func stop() {
		runTask?.cancel()
		runTask = nil
		connection?.close()
		connection = nil
		state = .off
	}

	private func stopListening(_ id: UUID) {
		guard let stream = listeners.removeValue(forKey: id)?.stream else { return }
		if !listeners.values.contains(where: { $0.stream == stream }), let connection {
			Task { try? await connection.send(stream.message("unsubscribe")) }
		}
	}

	private var streams: Set<StreamName> {
		Set(listeners.values.map(\.stream))
	}

	private func run() async {
		var failures = 0
		while !Task.isCancelled {
			state = .connecting
			do {
				let opened = try await connect()
				guard !Task.isCancelled else {
					opened.close()
					break
				}
				connection = opened
				for stream in streams {
					try await opened.send(stream.message("subscribe"))
				}
				state = .live
				failures = 0
				if hasBeenLive {
					broadcast(.missedEvents)
				}
				hasBeenLive = true
				while !Task.isCancelled {
					let text = try await opened.receive()
					if let message = StreamMessage.decode(text) {
						route(message)
					}
				}
			} catch {
				// Closed, refused or offline: wait, then try again.
			}
			connection?.close()
			connection = nil
			guard !Task.isCancelled else { break }
			state = .waiting
			let delay = retryDelays[min(failures, retryDelays.count - 1)]
			failures += 1
			try? await Task.sleep(for: delay)
		}
	}

	private func route(_ message: StreamMessage) {
		guard let stream = message.stream else { return }
		for listener in listeners.values where listener.stream.matches(stream) {
			listener.continuation.yield(.event(message.event))
		}
	}

	private func broadcast(_ signal: Signal) {
		for listener in listeners.values {
			listener.continuation.yield(signal)
		}
	}
}

/// The streaming address from the server's configuration, asked for once.
private actor StreamingBase {
	private let client: MastodonClient
	private var known: URL??

	init(client: MastodonClient) {
		self.client = client
	}

	func url() async -> URL? {
		if let known { return known }
		do {
			let found = try await client.instanceInfo().configuration?.urls?.streaming
			known = .some(found)
			return found
		} catch {
			// Try the server's own address; ask again next time.
			return nil
		}
	}
}
