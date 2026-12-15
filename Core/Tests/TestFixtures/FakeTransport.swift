import Foundation
import MastodonAPI

/// Serves canned responses by method and path, and records every request it got.
/// Requests nobody prepared a response for get a 404, so a test that forgets a
/// route fails loudly instead of hanging on the network.
public actor FakeTransport: HTTPTransport {
	public init() {}

	private var routes: [Route: Result<HTTPResponse, TransportError>] = [:]
	public private(set) var requests: [HTTPRequest] = []

	private struct Route: Hashable {
		let method: HTTPMethod
		let path: String
	}

	public func respond(to method: HTTPMethod = .get, _ path: String, with response: HTTPResponse) {
		routes[Route(method: method, path: path)] = .success(response)
	}

	public func respond(to method: HTTPMethod = .get, _ path: String, json: String, status: Int = 200, headers: HTTPHeaders = [:]) {
		var headers = headers
		headers["Content-Type"] = "application/json; charset=utf-8"
		respond(to: method, path, with: HTTPResponse(statusCode: status, headers: headers, body: Data(json.utf8)))
	}

	public func fail(_ method: HTTPMethod = .get, _ path: String, with error: TransportError) {
		routes[Route(method: method, path: path)] = .failure(error)
	}

	public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
		requests.append(request)
		switch routes[Route(method: request.method, path: request.url.path)] {
		case .success(let response):
			return response
		case .failure(let error):
			throw error
		case nil:
			return HTTPResponse(statusCode: 404, body: Data(#"{"error":"No fake route"}"#.utf8))
		}
	}
}
