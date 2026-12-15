import Foundation

/// Sends one HTTP request and returns the response, whatever the status code.
///
/// Everything in MastodonAPI talks to the network through this protocol, so
/// tests can swap in a fake that serves fixtures, and the URLSession details
/// (which differ on Linux and Windows) stay in one place.
///
/// Implementations throw `TransportError` when no response arrived at all, and
/// `CancellationError` when the calling task was cancelled. An HTTP error status
/// is not thrown: it comes back as a normal `HTTPResponse`.
public protocol HTTPTransport: Sendable {
	func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum HTTPMethod: String, Sendable {
	case get = "GET"
	case post = "POST"
	case put = "PUT"
	case patch = "PATCH"
	case delete = "DELETE"
}

public struct HTTPRequest: Sendable, Equatable {
	public var method: HTTPMethod
	public var url: URL
	public var headers: HTTPHeaders
	public var body: Data?

	public init(method: HTTPMethod = .get, url: URL, headers: HTTPHeaders = [:], body: Data? = nil) {
		self.method = method
		self.url = url
		self.headers = headers
		self.body = body
	}
}

public struct HTTPResponse: Sendable, Equatable {
	public var statusCode: Int
	public var headers: HTTPHeaders
	public var body: Data

	public init(statusCode: Int, headers: HTTPHeaders = [:], body: Data = Data()) {
		self.statusCode = statusCode
		self.headers = headers
		self.body = body
	}

	/// True for 2xx status codes.
	public var isSuccess: Bool {
		(200..<300).contains(statusCode)
	}
}

/// HTTP header fields, looked up without regard to case as HTTP requires.
/// Servers send `Link`, `link` or `LINK` interchangeably.
public struct HTTPHeaders: Sendable, Equatable, ExpressibleByDictionaryLiteral {
	/// Keyed by the lowercased name. Holds the name as last written, plus the value.
	private var fields: [String: (name: String, value: String)] = [:]

	public init() {}

	public init(_ dictionary: [String: String]) {
		for (name, value) in dictionary {
			self[name] = value
		}
	}

	public init(dictionaryLiteral elements: (String, String)...) {
		for (name, value) in elements {
			self[name] = value
		}
	}

	public subscript(name: String) -> String? {
		get { fields[name.lowercased()]?.value }
		set {
			if let newValue {
				fields[name.lowercased()] = (name, newValue)
			} else {
				fields[name.lowercased()] = nil
			}
		}
	}

	/// Every field with the name as it was written, sorted by name for stable output.
	public var all: [(name: String, value: String)] {
		fields.values.sorted { $0.name.lowercased() < $1.name.lowercased() }
	}

	public static func == (lhs: HTTPHeaders, rhs: HTTPHeaders) -> Bool {
		lhs.fields.mapValues(\.value) == rhs.fields.mapValues(\.value)
	}
}

/// Why no HTTP response arrived. Only the cases a person can act on are told
/// apart; turning these into spoken messages is the caller's job.
public enum TransportError: Error, Sendable, Equatable {
	/// The device has no usable network connection.
	case offline
	/// The server didn't answer in time.
	case timedOut
	/// The server's name couldn't be found (a typo in the instance name, or DNS).
	case serverNotFound
	/// The server was found but refused or dropped the connection.
	case cannotConnect
	/// The TLS connection failed, for example because of an invalid certificate.
	case insecureConnection
	/// Something came back that isn't a usable HTTP response.
	case invalidResponse
	/// Any other failure, with the platform's error code for diagnostics.
	case other(code: Int)
}
