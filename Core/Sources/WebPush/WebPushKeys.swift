#if canImport(CryptoKit)
import CryptoKit
#elseif canImport(Crypto)
import Crypto
#endif
import Foundation

#if canImport(CryptoKit) || canImport(Crypto)

/// The keys a push subscription is encrypted for. They're made on the
/// device and stay there (in the Keychain the extension can read); the
/// server only gets the public key and the auth secret.
public struct WebPushKeys: Codable, Sendable, Equatable {
	/// P-256 private key, 32 raw bytes.
	public let privateKey: Data
	/// 16 random bytes shared with the server.
	public let authSecret: Data

	public init(privateKey: Data, authSecret: Data) throws {
		_ = try P256.KeyAgreement.PrivateKey(rawRepresentation: privateKey)
		guard authSecret.count == 16 else {
			throw WebPushError.malformed("The auth secret must be 16 bytes.")
		}
		self.privateKey = privateKey
		self.authSecret = authSecret
	}

	public static func generate() -> WebPushKeys {
		var generator = SystemRandomNumberGenerator()
		let secret = Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
		// Both are valid by construction.
		return WebPushKeys(unchecked: P256.KeyAgreement.PrivateKey().rawRepresentation, authSecret: secret)
	}

	private init(unchecked privateKey: Data, authSecret: Data) {
		self.privateKey = privateKey
		self.authSecret = authSecret
	}

	/// The public key, uncompressed (65 bytes), for `subscription[keys][p256dh]`.
	public var publicKey: Data {
		(try? P256.KeyAgreement.PrivateKey(rawRepresentation: privateKey))?.publicKey.x963Representation ?? Data()
	}

	var agreementKey: P256.KeyAgreement.PrivateKey {
		get throws { try P256.KeyAgreement.PrivateKey(rawRepresentation: privateKey) }
	}
}

#endif

public enum WebPushError: Error, Equatable, CustomStringConvertible {
	case malformed(String)
	case unsupportedEncoding(String)
	case decryptionFailed

	public var description: String {
		switch self {
		case .malformed(let detail): "Malformed push: \(detail)"
		case .unsupportedEncoding(let encoding): "Unsupported push encoding \(encoding)."
		case .decryptionFailed: "The push couldn't be decrypted with this device's keys."
		}
	}
}
