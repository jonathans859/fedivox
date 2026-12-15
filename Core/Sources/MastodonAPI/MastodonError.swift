import Foundation

/// Everything that can go wrong talking to a Mastodon server, sorted into cases
/// the app reacts to differently. `message` is written to be read aloud: a
/// whole sentence that says what happened and, where there is one, what to do.
///
/// Cancellation is not a `MastodonError`: a cancelled request throws
/// `CancellationError`, which callers ignore.
public enum MastodonError: Error, Sendable, Equatable {
	case offline
	case timedOut
	case serverNotFound
	case cannotConnect
	case insecureConnection
	/// 401: the access token was revoked or has expired.
	case unauthorized
	/// 403. The server's own explanation, when it sent one.
	case forbidden(serverMessage: String?)
	/// 404 or 410: deleted, or never existed.
	case notFound
	/// 429. When the limit resets, if the server said.
	case rateLimited(retryAt: Date?)
	/// 422: the server refused the request's content. Its explanation is
	/// usually specific ("Text can't be blank"), so it's passed on.
	case unprocessable(serverMessage: String?)
	/// 5xx.
	case serverError(statusCode: Int)
	/// Any other status code that isn't success.
	case unexpectedStatus(statusCode: Int, serverMessage: String?)
	/// The response couldn't be read. `detail` is for logs, not for people.
	case invalidResponse(detail: String)
	/// A connection failure with no better description.
	case connectionFailed(code: Int)
	/// The person chose not to allow access on the server's sign-in page.
	case authorizationDenied
	/// Signing in failed for another reason.
	case authorizationFailed(serverMessage: String?)

	/// The message to show and speak, relative to the current time.
	public var message: String {
		message(now: Date())
	}

	public func message(now: Date) -> String {
		switch self {
		case .offline:
			return "You're offline. Check your internet connection and try again."
		case .timedOut:
			return "The server took too long to answer. Try again in a moment."
		case .serverNotFound:
			return "That server couldn't be found. Check the server name for typos."
		case .cannotConnect:
			return "The server can't be reached right now. Try again later."
		case .insecureConnection:
			return "A secure connection to the server couldn't be made."
		case .unauthorized:
			return "Your login is no longer valid. Sign in again."
		case .forbidden(let serverMessage):
			return Self.sentence(serverMessage) ?? "The server doesn't allow this."
		case .notFound:
			return "This couldn't be found. It may have been deleted."
		case .rateLimited(let retryAt):
			return "The server has received too many requests. \(Self.retryAdvice(until: retryAt, now: now))"
		case .unprocessable(let serverMessage):
			return Self.sentence(serverMessage) ?? "The server couldn't process this request."
		case .serverError:
			return "The server has a problem right now. Try again later."
		case .unexpectedStatus(let statusCode, let serverMessage):
			if let sentence = Self.sentence(serverMessage) {
				return sentence
			}
			return "The server answered with an unexpected error, code \(statusCode)."
		case .invalidResponse:
			return "The server's answer couldn't be read."
		case .connectionFailed(let code):
			return "The connection to the server failed, error \(code)."
		case .authorizationDenied:
			return "You didn't allow access, so you're not signed in."
		case .authorizationFailed(let serverMessage):
			return Self.sentence(serverMessage) ?? "Signing in failed. Try again."
		}
	}

	/// Server messages sometimes lack a final full stop, which makes VoiceOver
	/// run them into whatever is read next.
	private static func sentence(_ text: String?) -> String? {
		guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
			return nil
		}
		if let last = text.last, ".!?".contains(last) {
			return text
		}
		return text + "."
	}

	private static func retryAdvice(until retryAt: Date?, now: Date) -> String {
		guard let retryAt else {
			return "Try again in a few minutes."
		}
		let seconds = retryAt.timeIntervalSince(now)
		if seconds <= 60 {
			return "Try again in a minute."
		}
		let minutes = Int((seconds / 60).rounded(.up))
		return "Try again in \(minutes) minutes."
	}
}

extension MastodonError: LocalizedError {
	public var errorDescription: String? {
		message
	}
}

extension MastodonError {
	init(_ error: TransportError) {
		switch error {
		case .offline: self = .offline
		case .timedOut: self = .timedOut
		case .serverNotFound: self = .serverNotFound
		case .cannotConnect: self = .cannotConnect
		case .insecureConnection: self = .insecureConnection
		case .invalidResponse: self = .invalidResponse(detail: "Not an HTTP response")
		case .other(let code): self = .connectionFailed(code: code)
		}
	}

	/// The error for a response that isn't 2xx.
	init(response: HTTPResponse) {
		let body = try? JSONDecoder().decode(ErrorBody.self, from: response.body)
		// OAuth errors put a code in `error` ("invalid_grant") and the readable
		// text in `error_description`.
		let serverMessage = body?.errorDescription ?? body?.error
		switch response.statusCode {
		case 401:
			self = .unauthorized
		case 403:
			self = .forbidden(serverMessage: serverMessage)
		case 404, 410:
			self = .notFound
		case 422:
			self = .unprocessable(serverMessage: serverMessage)
		case 429:
			self = .rateLimited(retryAt: response.headers["X-RateLimit-Reset"].flatMap(MastodonJSON.parseDate))
		case 500..<600:
			self = .serverError(statusCode: response.statusCode)
		default:
			self = .unexpectedStatus(statusCode: response.statusCode, serverMessage: serverMessage)
		}
	}

	/// `{"error": "..."}`, the body of every Mastodon error response, plus
	/// `error_description` on OAuth errors.
	private struct ErrorBody: Decodable {
		let error: String?
		let errorDescription: String?

		enum CodingKeys: String, CodingKey {
			case error
			case errorDescription = "error_description"
		}
	}
}
