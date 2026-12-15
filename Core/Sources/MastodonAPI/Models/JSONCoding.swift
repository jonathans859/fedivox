import Foundation

/// The JSON decoder and encoder for Mastodon's API.
///
/// Keys are snake_case on the wire and camelCase in Swift. Dates come in three
/// shapes: with fractional seconds (`2026-12-15T08:37:58.000Z`), without them
/// (some other server software), and as a bare day (`last_status_at`:
/// `2026-12-15`). All three decode.
public enum MastodonJSON {
	public static func decoder() -> JSONDecoder {
		let decoder = JSONDecoder()
		decoder.keyDecodingStrategy = .convertFromSnakeCase
		decoder.dateDecodingStrategy = .custom { decoder in
			let container = try decoder.singleValueContainer()
			let text = try container.decode(String.self)
			guard let date = parseDate(text) else {
				throw DecodingError.dataCorruptedError(
					in: container,
					debugDescription: "Not a Mastodon date: \(text)"
				)
			}
			return date
		}
		return decoder
	}

	public static func encoder() -> JSONEncoder {
		let encoder = JSONEncoder()
		encoder.keyEncodingStrategy = .convertToSnakeCase
		encoder.dateEncodingStrategy = .custom { date, encoder in
			var container = encoder.singleValueContainer()
			try container.encode(date.formatted(withFraction))
		}
		encoder.outputFormatting = [.sortedKeys]
		return encoder
	}

	private static let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
	private static let withoutFraction = Date.ISO8601FormatStyle()
	private static let dayOnly = Date.ISO8601FormatStyle().year().month().day()

	static func parseDate(_ text: String) -> Date? {
		for style in [withFraction, withoutFraction, dayOnly] {
			if let date = try? style.parse(text) {
				return date
			}
		}
		return nil
	}
}

/// A URL that decodes to nil instead of failing when the server sends an empty
/// string, `null`, something unparseable, or leaves the key out. Servers do all
/// of these, and one bad avatar link must not drop a whole timeline.
@propertyWrapper
public struct LenientURL: Codable, Hashable, Sendable {
	public var wrappedValue: URL?

	public init(wrappedValue: URL?) {
		self.wrappedValue = wrappedValue
	}

	public init(from decoder: any Decoder) throws {
		let container = try decoder.singleValueContainer()
		if container.decodeNil() {
			wrappedValue = nil
		} else if let text = try? container.decode(String.self), !text.isEmpty {
			wrappedValue = URL(string: text)
		} else {
			wrappedValue = nil
		}
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.singleValueContainer()
		if let wrappedValue {
			try container.encode(wrappedValue.absoluteString)
		} else {
			try container.encodeNil()
		}
	}
}

extension KeyedDecodingContainer {
	/// Lets a missing key decode as a nil `LenientURL`, which synthesized
	/// `Codable` would otherwise reject.
	public func decode(_ type: LenientURL.Type, forKey key: Key) throws -> LenientURL {
		try decodeIfPresent(type, forKey: key) ?? LenientURL(wrappedValue: nil)
	}
}

/// Holds a value of the same type as its owner (a boost's original post, a
/// quoted post, an account's new account after a move). A struct can't contain
/// itself directly, so the value lives on the heap. It's immutable, so sharing
/// it is safe.
public final class Indirect<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
	public let value: Value

	public init(_ value: Value) {
		self.value = value
	}

	public required init(from decoder: any Decoder) throws {
		value = try decoder.singleValueContainer().decode(Value.self)
	}

	public func encode(to encoder: any Encoder) throws {
		var container = encoder.singleValueContainer()
		try container.encode(value)
	}

	public static func == (lhs: Indirect, rhs: Indirect) -> Bool {
		lhs.value == rhs.value
	}

	public func hash(into hasher: inout Hasher) {
		hasher.combine(value)
	}
}
