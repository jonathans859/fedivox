import Foundation
import TestFixtures
import Testing
@testable import MastodonAPI

private let instance = URL(string: "https://example.social")!
private let app = RegisteredApp(clientID: "client-1", clientSecret: "secret-1")
private let redirect = "fedivox://oauth-callback"

/// The example from RFC 7636, appendix B.
private let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
private let rfcChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
/// SHA-256 of the RFC's verifier, as the bytes its challenge encodes.
private let rfcDigest = Data([
	0x13, 0xD3, 0x1E, 0x96, 0x1A, 0x1A, 0xD8, 0xEC, 0x2F, 0x16, 0xB1, 0x0C, 0x4C, 0x98, 0x2E, 0x08,
	0x76, 0xA8, 0x78, 0xAD, 0x6D, 0xF1, 0x44, 0x56, 0x6E, 0xE1, 0x89, 0x4A, 0xCB, 0x70, 0xF9, 0xC3,
])

private func client() -> (MastodonClient, FakeTransport) {
	let fake = FakeTransport()
	return (MastodonClient(instance: instance, transport: fake), fake)
}

private func formFields(_ request: HTTPRequest?) -> [String: String] {
	let body = request?.body.map { String(decoding: $0, as: UTF8.self) } ?? ""
	var components = URLComponents()
	components.percentEncodedQuery = body
	var fields: [String: String] = [:]
	for item in components.queryItems ?? [] {
		fields[item.name] = item.value ?? ""
	}
	return fields
}

@Suite struct PKCETests {
	@Test func challengeMatchesTheRFCExample() {
		var hashed: Data?
		let pkce = PKCE(verifier: rfcVerifier) { input in
			hashed = input
			return rfcDigest
		}
		#expect(hashed == Data(rfcVerifier.utf8))
		#expect(pkce.challenge == rfcChallenge)
	}

	@Test func randomVerifiersAreLongEnoughAndURLSafe() {
		let verifier = OAuthRandom.token(bytes: 32)
		// RFC 7636 wants 43 to 128 characters from the unreserved set.
		#expect(verifier.count == 43)
		#expect(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
		#expect(verifier != OAuthRandom.token(bytes: 32))
	}
}

@Suite struct OAuthFlowTests {
	@Test func registersTheAppWithAForm() async throws {
		let (client, fake) = client()
		await fake.respond(to: .post, "/api/v1/apps", json: #"{"id":"9","name":"Fedivox","client_id":"client-1","client_secret":"secret-1","redirect_uri":"fedivox://oauth-callback"}"#)

		let registered = try await client.registerApp(name: "Fedivox", redirectURI: redirect, scopes: ["read", "write", "push"])

		#expect(registered == app)
		let request = await fake.requests.first
		#expect(request?.headers["Content-Type"] == "application/x-www-form-urlencoded")
		let fields = formFields(request)
		#expect(fields["client_name"] == "Fedivox")
		#expect(fields["redirect_uris"] == redirect)
		#expect(fields["scopes"] == "read write push")
	}

	@Test func authorizationURLCarriesEverything() throws {
		let (client, _) = client()
		let pkce = PKCE(verifier: rfcVerifier) { _ in rfcDigest }

		let request = client.authorizationRequest(app: app, redirectURI: redirect, scopes: ["read", "write"], pkce: pkce, forceLogin: true, state: "xyz")

		let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
		#expect(components.host == "example.social")
		#expect(components.path == "/oauth/authorize")
		let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
		#expect(query == [
			"response_type": "code",
			"client_id": "client-1",
			"redirect_uri": redirect,
			"scope": "read write",
			"state": "xyz",
			"code_challenge": rfcChallenge,
			"code_challenge_method": "S256",
			"force_login": "true",
		])
	}

	@Test func exchangesTheCodeWithTheVerifier() async throws {
		let (client, fake) = client()
		await fake.respond(to: .post, "/oauth/token", json: #"{"access_token":"tok","token_type":"Bearer","scope":"read write","created_at":1797323878}"#)
		let pkce = PKCE(verifier: rfcVerifier) { _ in rfcDigest }
		let request = client.authorizationRequest(app: app, redirectURI: redirect, scopes: ["read"], pkce: pkce)

		let token = try await client.accessToken(app: app, code: "the-code", request: request)

		#expect(token.accessToken == "tok")
		#expect(token.scope == "read write")
		let fields = formFields(await fake.requests.first)
		#expect(fields == [
			"grant_type": "authorization_code",
			"code": "the-code",
			"client_id": "client-1",
			"client_secret": "secret-1",
			"redirect_uri": redirect,
			"code_verifier": rfcVerifier,
		])
	}

	@Test func aRejectedCodeSpeaksTheDescriptionNotTheErrorCode() async {
		let (client, fake) = client()
		await fake.respond(to: .post, "/oauth/token", json: #"{"error":"invalid_grant","error_description":"The provided authorization grant is invalid, expired, revoked, does not match the redirection URI used in the authorization request, or was issued to another client."}"#, status: 400)
		let request = client.authorizationRequest(app: app, redirectURI: redirect, scopes: ["read"], pkce: nil)
		do {
			_ = try await client.accessToken(app: app, code: "old", request: request)
			Issue.record("Expected an error")
		} catch let error as MastodonError {
			#expect(error.message.hasPrefix("The provided authorization grant is invalid"))
			#expect(!error.message.contains("invalid_grant"))
		} catch {
			Issue.record("Wrong error type: \(error)")
		}
	}

	@Test func revokesTheToken() async throws {
		let (client, fake) = client()
		await fake.respond(to: .post, "/oauth/revoke", json: "{}")

		try await client.revoke(token: "tok", app: app)

		#expect(formFields(await fake.requests.first)["token"] == "tok")
	}

	@Test func formValuesAreFullyEscaped() {
		let body = String(decoding: FormBody.encode([("a b", "x&y=z+ü")]), as: UTF8.self)
		#expect(body == "a%20b=x%26y%3Dz%2B%C3%BC")
	}
}

@Suite struct AuthorizationCallbackTests {
	private let request = MastodonClient(instance: instance, transport: FakeTransport())
		.authorizationRequest(app: app, redirectURI: redirect, scopes: ["read"], pkce: nil, state: "abc")

	@Test func readsTheCode() throws {
		let url = try #require(URL(string: "fedivox://oauth-callback?code=c0de&state=abc"))
		#expect(try AuthorizationCallback.code(from: url, for: request) == "c0de")
	}

	@Test func aDifferentStateIsRejected() throws {
		let url = try #require(URL(string: "fedivox://oauth-callback?code=c0de&state=evil"))
		#expect(throws: MastodonError.authorizationFailed(serverMessage: nil)) {
			try AuthorizationCallback.code(from: url, for: request)
		}
	}

	@Test func denyingAccessIsItsOwnError() throws {
		let url = try #require(URL(string: "fedivox://oauth-callback?error=access_denied&error_description=The+resource+owner+denied&state=abc"))
		#expect(throws: MastodonError.authorizationDenied) {
			try AuthorizationCallback.code(from: url, for: request)
		}
	}

	@Test func otherServerErrorsKeepTheirDescription() throws {
		let url = try #require(URL(string: "fedivox://oauth-callback?error=invalid_scope&error_description=The%20requested%20scope%20is%20invalid&state=abc"))
		#expect(throws: MastodonError.authorizationFailed(serverMessage: "The requested scope is invalid")) {
			try AuthorizationCallback.code(from: url, for: request)
		}
	}
}
