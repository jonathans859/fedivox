import Foundation

/// The app's registration on one server, from `POST /api/v1/apps`. The secret
/// belongs in the Keychain together with the access token.
public struct RegisteredApp: Codable, Hashable, Sendable {
	public var clientID: String
	public var clientSecret: String

	enum CodingKeys: String, CodingKey {
		case clientID = "clientId"
		case clientSecret
	}

	public init(clientID: String, clientSecret: String) {
		self.clientID = clientID
		self.clientSecret = clientSecret
	}
}

/// From `POST /oauth/token`. Mastodon tokens don't expire and there are no
/// refresh tokens: a token works until it's revoked.
public struct AccessToken: Codable, Hashable, Sendable {
	public var accessToken: String
	public var tokenType: String
	/// The scopes actually granted, space-separated.
	public var scope: String
}

/// Proof Key for Code Exchange (RFC 7636): ties the authorization code to this
/// sign-in, so an intercepted code is useless to anyone else.
///
/// SHA-256 is passed in because CryptoKit only exists on Apple platforms: the app
/// passes `{ Data(SHA256.hash(data: $0)) }`.
public struct PKCE: Sendable, Hashable {
	public let verifier: String
	public let challenge: String

	public init(verifier: String = OAuthRandom.token(bytes: 32), sha256: (Data) -> Data) {
		self.verifier = verifier
		self.challenge = Base64URL.encode(sha256(Data(verifier.utf8)))
	}
}

/// Everything needed to send a person to the server's sign-in page and to
/// check what comes back.
public struct AuthorizationRequest: Sendable, Hashable {
	/// The page to open in `ASWebAuthenticationSession`.
	public let url: URL
	/// A random value the callback must echo, so a callback from some other
	/// sign-in can't be slipped in.
	public let state: String
	public let pkce: PKCE?
	public let redirectURI: String
}

/// Random values for OAuth, from the system's cryptographically secure generator
/// (arc4random on Apple platforms, getrandom on Linux, BCryptGenRandom on Windows).
public enum OAuthRandom {
	public static func token(bytes count: Int) -> String {
		var generator = SystemRandomNumberGenerator()
		let bytes = (0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
		return Base64URL.encode(Data(bytes))
	}
}

enum Base64URL {
	static func encode(_ data: Data) -> String {
		data.base64EncodedString()
			.replacingOccurrences(of: "+", with: "-")
			.replacingOccurrences(of: "/", with: "_")
			.replacingOccurrences(of: "=", with: "")
	}
}

/// Reads the redirect the server sends back after the sign-in page.
public enum AuthorizationCallback {
	/// The authorization code from the callback URL.
	///
	/// Throws `MastodonError.authorizationDenied` when the person chose not to
	/// allow access, and `.authorizationFailed` for anything else, including a
	/// `state` that doesn't match.
	public static func code(from callback: URL, for request: AuthorizationRequest) throws -> String {
		let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
		func value(_ name: String) -> String? {
			items.first { $0.name == name }?.value
		}
		if let error = value("error") {
			if error == "access_denied" {
				throw MastodonError.authorizationDenied
			}
			throw MastodonError.authorizationFailed(serverMessage: value("error_description"))
		}
		guard value("state") == request.state else {
			throw MastodonError.authorizationFailed(serverMessage: nil)
		}
		guard let code = value("code"), !code.isEmpty else {
			throw MastodonError.authorizationFailed(serverMessage: nil)
		}
		return code
	}
}

/// The redirect for testing without an app: the server shows the code on a
/// page instead of redirecting.
public let outOfBandRedirectURI = "urn:ietf:wg:oauth:2.0:oob"

extension MastodonClient {
	/// Registers this app on the server. Do it once per server and keep the result.
	public func registerApp(name: String, redirectURI: String, scopes: [String], website: URL? = nil) async throws -> RegisteredApp {
		var fields = [
			("client_name", name),
			("redirect_uris", redirectURI),
			("scopes", scopes.joined(separator: " ")),
		]
		if let website {
			fields.append(("website", website.absoluteString))
		}
		return try await postForm("/api/v1/apps", fields: fields)
	}

	/// Builds the sign-in page URL. Doesn't touch the network.
	///
	/// `forceLogin` asks the server to show its login form even when the browser
	/// is already signed in, which is how a second account gets added.
	public func authorizationRequest(
		app: RegisteredApp,
		redirectURI: String,
		scopes: [String],
		pkce: PKCE?,
		forceLogin: Bool = false,
		state: String = OAuthRandom.token(bytes: 16)
	) -> AuthorizationRequest {
		var query = [
			URLQueryItem(name: "response_type", value: "code"),
			URLQueryItem(name: "client_id", value: app.clientID),
			URLQueryItem(name: "redirect_uri", value: redirectURI),
			URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
			URLQueryItem(name: "state", value: state),
		]
		if let pkce {
			query.append(URLQueryItem(name: "code_challenge", value: pkce.challenge))
			query.append(URLQueryItem(name: "code_challenge_method", value: "S256"))
		}
		if forceLogin {
			query.append(URLQueryItem(name: "force_login", value: "true"))
		}
		return AuthorizationRequest(
			url: url(for: "/oauth/authorize", query: query),
			state: state,
			pkce: pkce,
			redirectURI: redirectURI
		)
	}

	/// Exchanges the code from the callback for an access token.
	public func accessToken(app: RegisteredApp, code: String, request: AuthorizationRequest) async throws -> AccessToken {
		var fields = [
			("grant_type", "authorization_code"),
			("code", code),
			("client_id", app.clientID),
			("client_secret", app.clientSecret),
			("redirect_uri", request.redirectURI),
		]
		if let pkce = request.pkce {
			fields.append(("code_verifier", pkce.verifier))
		}
		return try await postForm("/oauth/token", fields: fields)
	}

	/// Signs out: the token stops working on the server.
	public func revoke(token: String, app: RegisteredApp) async throws {
		let _: EmptyResponse = try await postForm("/oauth/revoke", fields: [
			("client_id", app.clientID),
			("client_secret", app.clientSecret),
			("token", token),
		])
	}
}

/// Matches any JSON body, for endpoints whose answer carries nothing (`{}`).
struct EmptyResponse: Decodable {
	init(from decoder: any Decoder) throws {}
}

/// `application/x-www-form-urlencoded`, which every OAuth server accepts.
enum FormBody {
	private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

	static func encode(_ fields: [(String, String)]) -> Data {
		let pairs = fields.map { name, value in
			"\(escape(name))=\(escape(value))"
		}
		return Data(pairs.joined(separator: "&").utf8)
	}

	private static func escape(_ text: String) -> String {
		text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text
	}
}
