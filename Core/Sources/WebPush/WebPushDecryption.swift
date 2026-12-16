#if canImport(CryptoKit)
import CryptoKit
#elseif canImport(Crypto)
import Crypto
#endif
import Foundation

#if canImport(CryptoKit) || canImport(Crypto)

/// Decrypts a Web Push message body.
///
/// - `aes128gcm` (RFC 8291 + RFC 8188): salt, record size, the sender's key
///   and the ciphertext are all in the body.
/// - `aesgcm` (the draft Mastodon used before 4.4, and still uses for
///   subscriptions without `standard`): the sender's key and the salt come
///   in the `Crypto-Key` and `Encryption` headers, which the relay passes on.
///
/// Only single-record messages: Mastodon's pushes are small.
public enum WebPushDecryption {
	public static func decrypt(_ body: Data, encoding: String, serverKey: Data? = nil, salt: Data? = nil, keys: WebPushKeys) throws -> Data {
		switch encoding.lowercased() {
		case "aes128gcm":
			return try aes128gcm(body, keys: keys)
		case "aesgcm":
			guard let serverKey, let salt else {
				throw WebPushError.malformed("aesgcm needs the server's key and the salt.")
			}
			return try aesgcm(body, serverKey: serverKey, salt: salt, keys: keys)
		default:
			throw WebPushError.unsupportedEncoding(encoding)
		}
	}

	private static func aes128gcm(_ body: Data, keys: WebPushKeys) throws -> Data {
		let bytes = [UInt8](body)
		guard bytes.count > 21 else {
			throw WebPushError.malformed("The header is cut short.")
		}
		let salt = Data(bytes[0..<16])
		let recordSize = bytes[16..<20].reduce(0) { $0 << 8 | Int($1) }
		let idLength = Int(bytes[20])
		guard bytes.count > 21 + idLength, idLength == 65 else {
			throw WebPushError.malformed("The sender's key is missing.")
		}
		let serverKey = Data(bytes[21..<(21 + idLength)])
		let ciphertext = Data(bytes[(21 + idLength)...])
		guard ciphertext.count <= recordSize else {
			throw WebPushError.malformed("More than one record.")
		}
		let (shared, receiverKey) = try agree(keys: keys, serverKey: serverKey)
		let ikm = shared.hkdfDerivedSymmetricKey(
			using: SHA256.self,
			salt: keys.authSecret,
			sharedInfo: Data("WebPush: info\0".utf8) + receiverKey + serverKey,
			outputByteCount: 32
		)
		let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data("Content-Encoding: aes128gcm\0".utf8), outputByteCount: 16)
		let nonce = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data("Content-Encoding: nonce\0".utf8), outputByteCount: 12)
		var plaintext = [UInt8](try open(ciphertext, key: key, nonce: nonce))
		// Padding: the last record ends with 0x02, then zeros.
		while plaintext.last == 0 {
			plaintext.removeLast()
		}
		guard plaintext.last == 2 else {
			throw WebPushError.malformed("The padding delimiter is missing.")
		}
		plaintext.removeLast()
		return Data(plaintext)
	}

	private static func aesgcm(_ body: Data, serverKey: Data, salt: Data, keys: WebPushKeys) throws -> Data {
		let (shared, receiverKey) = try agree(keys: keys, serverKey: serverKey)
		let ikm = shared.hkdfDerivedSymmetricKey(
			using: SHA256.self,
			salt: keys.authSecret,
			sharedInfo: Data("Content-Encoding: auth\0".utf8),
			outputByteCount: 32
		)
		func length(_ key: Data) -> Data { Data([UInt8(key.count >> 8), UInt8(key.count & 0xFF)]) }
		let context = Data("P-256\0".utf8) + length(receiverKey) + receiverKey + length(serverKey) + serverKey
		let key = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data("Content-Encoding: aesgcm\0".utf8) + context, outputByteCount: 16)
		let nonce = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data("Content-Encoding: nonce\0".utf8) + context, outputByteCount: 12)
		let plaintext = [UInt8](try open(body, key: key, nonce: nonce))
		// Padding comes first: its length in two bytes, then that many zeros.
		guard plaintext.count >= 2 else {
			throw WebPushError.malformed("The padding length is missing.")
		}
		let padding = Int(plaintext[0]) << 8 | Int(plaintext[1])
		guard plaintext.count >= 2 + padding else {
			throw WebPushError.malformed("The padding is longer than the message.")
		}
		return Data(plaintext[(2 + padding)...])
	}

	private static func agree(keys: WebPushKeys, serverKey: Data) throws -> (SharedSecret, Data) {
		let privateKey = try keys.agreementKey
		let sender: P256.KeyAgreement.PublicKey
		do {
			sender = try P256.KeyAgreement.PublicKey(x963Representation: serverKey)
		} catch {
			throw WebPushError.malformed("The sender's key isn't a P-256 point.")
		}
		return (try privateKey.sharedSecretFromKeyAgreement(with: sender), privateKey.publicKey.x963Representation)
	}

	private static func open(_ ciphertext: Data, key: SymmetricKey, nonce: SymmetricKey) throws -> Data {
		let nonceBytes = nonce.withUnsafeBytes { Data($0) }
		do {
			let box = try AES.GCM.SealedBox(combined: nonceBytes + ciphertext)
			return try AES.GCM.open(box, using: key)
		} catch {
			throw WebPushError.decryptionFailed
		}
	}
}

#endif
