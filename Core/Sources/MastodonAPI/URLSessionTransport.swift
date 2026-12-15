import Foundation
#if canImport(FoundationNetworking)
// URLSession lives here on Linux and Windows.
import FoundationNetworking
#endif

/// The real transport, on top of URLSession.
///
/// Uses an ephemeral session by default: nothing (responses, cookies, the
/// Authorization header's results) is written to disk.
public struct URLSessionTransport: HTTPTransport {
	private let session: URLSession

	public init(session: URLSession) {
		self.session = session
	}

	public init(timeout: TimeInterval = 30) {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.timeoutIntervalForRequest = timeout
		self.session = URLSession(configuration: configuration)
	}

	public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
		let data: Data
		let response: URLResponse
		do {
			(data, response) = try await session.data(for: Self.urlRequest(for: request))
		} catch let error as URLError {
			throw Self.transportError(for: error)
		}
		return try Self.httpResponse(data: data, response: response)
	}

	static func urlRequest(for request: HTTPRequest) -> URLRequest {
		var urlRequest = URLRequest(url: request.url)
		urlRequest.httpMethod = request.method.rawValue
		for field in request.headers.all {
			urlRequest.setValue(field.value, forHTTPHeaderField: field.name)
		}
		urlRequest.httpBody = request.body
		return urlRequest
	}

	static func httpResponse(data: Data, response: URLResponse) throws -> HTTPResponse {
		guard let http = response as? HTTPURLResponse else {
			throw TransportError.invalidResponse
		}
		var headers = HTTPHeaders()
		for (name, value) in http.allHeaderFields {
			headers[String(describing: name)] = String(describing: value)
		}
		return HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
	}

	/// Maps URLSession's error codes onto the few cases callers can act on.
	/// A cancelled request becomes `CancellationError`, like any other
	/// cancelled task.
	static func transportError(for error: URLError) -> any Error {
		switch error.code {
		case .cancelled:
			return CancellationError()
		case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
			return TransportError.offline
		case .timedOut:
			return TransportError.timedOut
		case .cannotFindHost, .dnsLookupFailed:
			return TransportError.serverNotFound
		case .cannotConnectToHost:
			return TransportError.cannotConnect
		case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
			.serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
			.clientCertificateRejected, .clientCertificateRequired:
			return TransportError.insecureConnection
		case .badServerResponse, .cannotParseResponse, .zeroByteResource:
			return TransportError.invalidResponse
		default:
			return TransportError.other(code: error.code.rawValue)
		}
	}
}
