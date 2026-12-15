import Foundation

/// Passes requests on, and reports when a server rejects a login (401 on a
/// request that carried one), so the app can ask for a new sign-in in one
/// place instead of every screen showing its own error.
public struct LoginWatchingTransport: HTTPTransport {
	private let base: any HTTPTransport
	private let onRejected: @Sendable (_ accessToken: String) -> Void

	/// - Parameter onRejected: Called with the rejected token. Runs on the
	///   request's task; hop to the main actor before touching UI state.
	public init(_ base: any HTTPTransport, onRejected: @escaping @Sendable (_ accessToken: String) -> Void) {
		self.base = base
		self.onRejected = onRejected
	}

	public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
		let response = try await base.send(request)
		if response.statusCode == 401, let authorization = request.headers["Authorization"], authorization.hasPrefix("Bearer ") {
			onRejected(String(authorization.dropFirst("Bearer ".count)))
		}
		return response
	}
}
