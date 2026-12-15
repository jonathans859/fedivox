import Foundation
import TestFixtures
@testable import MastodonAPI

/// Decodes shared fixtures with the API's decoder.
enum Fixture {
	static func data(_ name: String) throws -> Data {
		try TestFixtures.data(name)
	}

	static func decode<T: Decodable>(_ type: T.Type, from name: String) throws -> T {
		try MastodonJSON.decoder().decode(type, from: data(name))
	}
}
