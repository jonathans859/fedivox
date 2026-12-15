import Foundation
@testable import MastodonAPI

/// Loads JSON fixtures from the test bundle. The fixtures follow the real API's
/// field layout (captured from live servers) with made-up people and posts.
enum Fixture {
	struct Missing: Error, CustomStringConvertible {
		let name: String
		var description: String { "No fixture named \(name).json" }
	}

	static func data(_ name: String) throws -> Data {
		guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
			throw Missing(name: name)
		}
		return try Data(contentsOf: url)
	}

	static func decode<T: Decodable>(_ type: T.Type, from name: String) throws -> T {
		try MastodonJSON.decoder().decode(type, from: data(name))
	}
}
