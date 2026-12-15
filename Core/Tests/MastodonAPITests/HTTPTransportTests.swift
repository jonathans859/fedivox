import Foundation
import TestFixtures
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import MastodonAPI

private let instance = URL(string: "https://example.social")!

@Suite struct HTTPHeadersTests {
	@Test func lookupIgnoresCase() {
		let headers: HTTPHeaders = ["Link": "<https://example.social/next>; rel=\"next\""]
		#expect(headers["link"] == headers["LINK"])
		#expect(headers["link"] != nil)
	}

	@Test func settingADifferentCaseReplacesTheField() {
		var headers: HTTPHeaders = ["Content-Type": "text/html"]
		headers["content-type"] = "application/json"
		#expect(headers.all.count == 1)
		#expect(headers["Content-Type"] == "application/json")
	}

	@Test func settingNilRemovesTheField() {
		var headers: HTTPHeaders = ["Authorization": "Bearer abc"]
		headers["authorization"] = nil
		#expect(headers["Authorization"] == nil)
		#expect(headers.all.isEmpty)
	}

	@Test func equalityIgnoresCaseOfNames() {
		let a: HTTPHeaders = ["Accept": "application/json"]
		let b: HTTPHeaders = ["accept": "application/json"]
		#expect(a == b)
	}
}

@Suite struct URLSessionTransportTests {
	@Test func buildsTheURLRequest() {
		let request = HTTPRequest(
			method: .post,
			url: instance.appendingPathComponent("api/v1/statuses"),
			headers: ["Authorization": "Bearer token", "Content-Type": "application/json"],
			body: Data(#"{"status":"Hello"}"#.utf8)
		)
		let urlRequest = URLSessionTransport.urlRequest(for: request)
		#expect(urlRequest.httpMethod == "POST")
		#expect(urlRequest.url == request.url)
		#expect(urlRequest.value(forHTTPHeaderField: "authorization") == "Bearer token")
		#expect(urlRequest.value(forHTTPHeaderField: "Content-Type") == "application/json")
		#expect(urlRequest.httpBody == request.body)
	}

	@Test func readsStatusHeadersAndBody() throws {
		let url = instance.appendingPathComponent("api/v1/timelines/home")
		let http = try #require(HTTPURLResponse(
			url: url,
			statusCode: 429,
			httpVersion: "HTTP/1.1",
			headerFields: ["X-RateLimit-Remaining": "0"]
		))
		let response = try URLSessionTransport.httpResponse(data: Data("[]".utf8), response: http)
		#expect(response.statusCode == 429)
		#expect(!response.isSuccess)
		#expect(response.headers["x-ratelimit-remaining"] == "0")
		#expect(response.body == Data("[]".utf8))
	}

	@Test func aNonHTTPResponseIsInvalid() {
		let plain = URLResponse(url: instance, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
		#expect(throws: TransportError.invalidResponse) {
			try URLSessionTransport.httpResponse(data: Data(), response: plain)
		}
	}

	@Test(arguments: [
		(URLError.Code.notConnectedToInternet, TransportError.offline),
		(.networkConnectionLost, .offline),
		(.timedOut, .timedOut),
		(.cannotFindHost, .serverNotFound),
		(.cannotConnectToHost, .cannotConnect),
		(.serverCertificateUntrusted, .insecureConnection),
		(.badServerResponse, .invalidResponse),
		(.badURL, .other(code: URLError.Code.badURL.rawValue)),
	])
	func mapsURLErrors(code: URLError.Code, expected: TransportError) {
		let mapped = URLSessionTransport.transportError(for: URLError(code))
		#expect(mapped as? TransportError == expected)
	}

	@Test func aCancelledRequestBecomesCancellationError() {
		let mapped = URLSessionTransport.transportError(for: URLError(.cancelled))
		#expect(mapped is CancellationError)
	}
}

@Suite struct FakeTransportTests {
	@Test func servesRoutesAndRecordsRequests() async throws {
		let fake = FakeTransport()
		await fake.respond(to: .get, "/api/v1/instance", json: #"{"uri":"example.social"}"#)
		let response = try await fake.send(HTTPRequest(url: instance.appendingPathComponent("api/v1/instance")))
		#expect(response.statusCode == 200)
		#expect(await fake.requests.count == 1)
	}

	@Test func unknownRoutesGet404() async throws {
		let fake = FakeTransport()
		let response = try await fake.send(HTTPRequest(url: instance.appendingPathComponent("api/v1/nothing")))
		#expect(response.statusCode == 404)
	}

	@Test func failuresAreThrown() async {
		let fake = FakeTransport()
		await fake.fail(.get, "/api/v1/instance", with: .offline)
		await #expect(throws: TransportError.offline) {
			try await fake.send(HTTPRequest(url: instance.appendingPathComponent("api/v1/instance")))
		}
	}
}
