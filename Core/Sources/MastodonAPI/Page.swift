import Foundation

/// One page of a list endpoint (a timeline, notifications, followers, ...).
public struct Page<Element: Sendable>: Sendable {
	public var items: [Element]
	/// Older items. Nil at the end of the list.
	public var next: PageCursor<Element>?
	/// Newer items. Nil when the server doesn't offer them.
	public var previous: PageCursor<Element>?
	/// Items the server sent that couldn't be read. They are left out of
	/// `items` so one odd post doesn't empty a whole timeline.
	public var unreadableCount: Int

	public init(items: [Element], next: PageCursor<Element>? = nil, previous: PageCursor<Element>? = nil, unreadableCount: Int = 0) {
		self.items = items
		self.next = next
		self.previous = previous
		self.unreadableCount = unreadableCount
	}
}

extension Page: Equatable where Element: Equatable {}

/// Where to fetch another page, exactly as the server's `Link` header gave it.
///
/// Endpoints page differently (`max_id`, `min_id`, `offset`, ...), so the URL is
/// kept whole rather than rebuilt. Cursors only exist for URLs on the same
/// server as the request, so following one never sends the access token
/// anywhere else. The element type keeps a timeline cursor from being used to
/// load, say, accounts.
public struct PageCursor<Element>: Sendable, Hashable {
	public let url: URL

	init(url: URL) {
		self.url = url
	}
}

/// Parses an RFC 8288 `Link` header:
/// `<https://a/x?max_id=1>; rel="next", <https://a/x?min_id=2>; rel="prev"`.
enum LinkHeader {
	/// Maps each `rel` value to its URL. Relative URLs are resolved against `base`.
	static func parse(_ value: String, relativeTo base: URL) -> [String: URL] {
		var links: [String: URL] = [:]
		for entry in splitEntries(value) {
			guard
				let open = entry.firstIndex(of: "<"),
				let close = entry[open...].firstIndex(of: ">"),
				let url = URL(string: String(entry[entry.index(after: open)..<close]), relativeTo: base)?.absoluteURL
			else {
				continue
			}
			for parameter in entry[entry.index(after: close)...].split(separator: ";") {
				let parts = parameter.split(separator: "=", maxSplits: 1)
				guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "rel" else {
					continue
				}
				let relations = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).split(separator: " ")
				for relation in relations where links[relation.lowercased()] == nil {
					links[relation.lowercased()] = url
				}
			}
		}
		return links
	}

	/// Splits on commas that are outside `<...>`, since URLs may contain commas.
	private static func splitEntries(_ value: String) -> [Substring] {
		var entries: [Substring] = []
		var insideURL = false
		var start = value.startIndex
		for index in value.indices {
			switch value[index] {
			case "<": insideURL = true
			case ">": insideURL = false
			case "," where !insideURL:
				entries.append(value[start..<index])
				start = value.index(after: index)
			default: break
			}
		}
		entries.append(value[start...])
		return entries
	}
}

extension URL {
	/// Same scheme, host and port, with default ports filled in, so
	/// `https://a.social` and `https://A.social:443/x` match.
	func hasSameOrigin(as other: URL) -> Bool {
		guard
			let scheme = scheme?.lowercased(), scheme == other.scheme?.lowercased(),
			let host = host?.lowercased(), host == other.host?.lowercased()
		else {
			return false
		}
		return effectivePort == other.effectivePort
	}

	private var effectivePort: Int? {
		if let port {
			return port
		}
		switch scheme?.lowercased() {
		case "https": return 443
		case "http": return 80
		default: return nil
		}
	}
}

/// Decodes an array element by element, keeping the elements that decode.
struct LossyArray<Element: Decodable>: Decodable {
	var elements: [Element] = []
	var failures = 0

	init(from decoder: any Decoder) throws {
		var container = try decoder.unkeyedContainer()
		while !container.isAtEnd {
			// Attempt always decodes, so the container always moves on by
			// exactly one element, whether or not the element itself was valid.
			if let element = try container.decode(Attempt.self).element {
				elements.append(element)
			} else {
				failures += 1
			}
		}
	}

	private struct Attempt: Decodable {
		let element: Element?

		init(from decoder: any Decoder) throws {
			element = try? Element(from: decoder)
		}
	}
}
