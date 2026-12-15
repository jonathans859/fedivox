import Foundation

/// Turns what someone types into the server field into the server's address.
public enum ServerAddress {
	/// Accepts `example.social`, `@alice@example.social`, `alice@example.social`
	/// and links like `https://example.social/@alice`. Always HTTPS.
	public static func parse(_ input: String) throws(ServerAddressError) -> URL {
		var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { throw .empty }

		if let scheme = text.range(of: "://") {
			// A pasted link: keep only the host (and port).
			text = String(text[scheme.upperBound...])
			if let slash = text.firstIndex(where: { "/?#".contains($0) }) {
				text = String(text[..<slash])
			}
		} else if let at = text.lastIndex(of: "@") {
			// A handle: the server comes after the last @.
			text = String(text[text.index(after: at)...])
		}
		if let slash = text.firstIndex(of: "/") {
			text = String(text[..<slash])
		}
		text = text.lowercased()

		guard !text.isEmpty else { throw .missingServer }
		guard !text.contains(where: { $0.isWhitespace || "@\\".contains($0) }) else { throw .invalid }
		var components = URLComponents()
		components.scheme = "https"
		let parts = text.split(separator: ":", omittingEmptySubsequences: false)
		guard parts.count <= 2, let host = parts.first, !host.isEmpty else { throw .invalid }
		components.host = String(host)
		if parts.count == 2 {
			guard let port = Int(parts[1]), (1...65535).contains(port) else { throw .invalid }
			components.port = port
		}
		guard host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."),
			let url = components.url
		else {
			throw .invalid
		}
		return url
	}
}

public enum ServerAddressError: Error, Sendable, Hashable {
	case empty
	case missingServer
	case invalid

	public var message: String {
		switch self {
		case .empty: "Enter the name of your Mastodon server, like mastodon.social."
		case .missingServer: "That handle has no server in it. Enter it like alice@mastodon.social."
		case .invalid: "That doesn't look like a server name. Enter it like mastodon.social."
		}
	}
}
