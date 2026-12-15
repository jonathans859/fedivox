import Foundation

/// JSON and text fixtures shared by the test targets. The `live-*` files are real
/// API responses, anonymized (see Tools/fixtures); the rest are handwritten in
/// the real field layout.
public enum TestFixtures {
	public struct Missing: Error, CustomStringConvertible {
		public let name: String
		public var description: String { "No fixture named \(name)" }
	}

	public static func data(_ name: String, extension ext: String = "json") throws -> Data {
		guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
			throw Missing(name: "\(name).\(ext)")
		}
		return try Data(contentsOf: url)
	}

	public static func text(_ name: String, extension ext: String = "txt") throws -> String {
		String(decoding: try data(name, extension: ext), as: UTF8.self)
	}
}
