#if DEBUG
import ClientModel
import Foundation
import MastodonAPI

/// What the app runs with in UI tests: sample data instead of a server, so
/// every screen can be opened and audited without a login. Debug builds only;
/// the sample data isn't in release builds at all.
enum DemoMode {
	/// Signed in to a sample account, with a timeline to read.
	case signedIn
	/// No account: the sign-in screen.
	case signedOut

	/// From the launch arguments `-demo` and `-demo-signed-out`.
	static var current: DemoMode? {
		let arguments = ProcessInfo.processInfo.arguments
		if arguments.contains("-demo-signed-out") { return .signedOut }
		if arguments.contains("-demo") { return .signedIn }
		return nil
	}

	static let account = SignedInAccount(
		server: URL(string: "https://home.example")!,
		accountID: "1",
		username: "demo",
		displayName: "Demo",
		app: RegisteredApp(clientID: "demo", clientSecret: "demo"),
		accessToken: "demo"
	)
}

/// Keeps "secrets" in memory, so the demo never touches the Keychain.
final class DemoSecretStore: SecretStore, @unchecked Sendable {
	private let lock = NSLock()
	private var values: [String: Data] = [:]

	func data(for key: String) throws -> Data? {
		lock.withLock { values[key] }
	}

	func setData(_ data: Data?, for key: String) throws {
		lock.withLock { values[key] = data }
	}
}

/// Answers the API from the sample JSON bundled in debug builds (the same
/// anonymised captures the Core tests use), by path, whatever the server.
struct DemoTransport: HTTPTransport {
	private static let directory = Bundle.main.url(forResource: "Fixtures", withExtension: nil)

	func send(_ request: HTTPRequest) async throws -> HTTPResponse {
		let parts = request.url.path.split(separator: "/").map(String.init)
		switch parts {
		case ["api", "v1", "timelines", "home"], ["api", "v1", "timelines", "public"], ["api", "v1", "bookmarks"], ["api", "v1", "favourites"]:
			return Self.json("live-home")
		case let path where path.count == 5 && path.starts(with: ["api", "v1", "timelines"]):
			return Self.json("live-home")
		case ["api", "v1", "lists"]:
			return Self.json(text: #"[{"id":"1","title":"Friends"},{"id":"2","title":"Accessibility people"}]"#)
		case ["api", "v1", "followed_tags"]:
			return Self.json(text: #"[{"name":"accessibility","url":"https://home.example/tags/accessibility"}]"#)
		case ["api", "v1", "notifications", "unread_count"]:
			return Self.json(text: #"{"count":3}"#)
		case ["api", "v1", "notifications"]:
			return Self.json("live-notifications")
		case ["api", "v1", "markers"]:
			return Self.json(text: "{}")
		case let path where path.count == 5 && path.starts(with: ["api", "v1", "statuses"]) && (path[4] == "reblogged_by" || path[4] == "favourited_by"):
			return Self.json(text: "[\(Self.text("live-verify-credentials"))]")
		case let path where path.count == 5 && path.starts(with: ["api", "v1", "statuses"]) && path[4] == "context":
			return Self.json("live-context")
		case let path where path.count == 4 && path.starts(with: ["api", "v1", "statuses"]):
			return Self.status(id: path[3])
		case ["api", "v1", "accounts", "lookup"]:
			return Self.json("live-verify-credentials")
		case ["api", "v2", "search"]:
			return Self.json(text: "{\"accounts\":[\(Self.text("live-verify-credentials"))],\"statuses\":[],\"hashtags\":[{\"name\":\"accessibility\",\"url\":\"https://home.example/tags/accessibility\"}]}")
		case let path where path.count == 5 && path.starts(with: ["api", "v1", "accounts"]) && path[4] == "statuses":
			return Self.json("live-home")
		case ["api", "v1", "accounts", "relationships"]:
			return Self.json(text: #"[{"id":"1","following":true,"showing_reblogs":true,"notifying":false,"followed_by":true,"blocking":false,"muting":false,"requested":false}]"#)
		case let path where path.count == 5 && path.starts(with: ["api", "v1", "accounts"]) && ["follow", "unfollow", "mute", "unmute", "block", "unblock"].contains(path[4]):
			return Self.json(text: #"{"id":"1","following":true,"showing_reblogs":true,"notifying":false,"followed_by":true,"blocking":false,"muting":false,"requested":false}"#)
		case let path where path.count == 5 && path.starts(with: ["api", "v1", "accounts"]) && (path[4] == "followers" || path[4] == "following"):
			return Self.json(text: "[\(Self.text("live-verify-credentials"))]")
		case let path where path.count == 5 && path.starts(with: ["api", "v1", "accounts"]) && path[4] == "featured_tags":
			return Self.json(text: #"[{"id":"1","name":"accessibility","url":"https://home.example/tags/accessibility","statuses_count":"12","last_status_at":"2026-12-14"}]"#)
		case let path where path.count == 4 && path.starts(with: ["api", "v1", "accounts"]):
			return Self.json("live-verify-credentials")
		default:
			return HTTPResponse(statusCode: 404, body: Data(#"{"error":"Record not found"}"#.utf8))
		}
	}

	/// A post from the sample timeline (or the sample post), with counts set
	/// so the boost and favourite lists can be opened.
	private static func status(id: String) -> HTTPResponse {
		let posts = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url("live-home")))) as? [[String: Any]] ?? []
		let shown = posts.map { ($0["reblog"] as? [String: Any]) ?? $0 }
		let sample = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url("live-status")))) as? [String: Any]
		guard var post = shown.first(where: { $0["id"] as? String == id }) ?? sample else { return json("live-status") }
		post["reblogs_count"] = 3
		post["favourites_count"] = 5
		guard let body = try? JSONSerialization.data(withJSONObject: post) else { return json("live-status") }
		return HTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: body)
	}

	private static func url(_ name: String) -> URL {
		(directory ?? Bundle.main.bundleURL).appendingPathComponent("\(name).json")
	}

	private static func text(_ name: String) -> String {
		(try? String(contentsOf: url(name), encoding: .utf8)) ?? "{}"
	}

	private static func json(_ name: String) -> HTTPResponse {
		json(text: text(name))
	}

	private static func json(text: String) -> HTTPResponse {
		HTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(text.utf8))
	}
}
#endif
