import ClientModel
import Foundation
import Security

/// Secrets in the Keychain, as generic passwords under one service.
///
/// Readable after the first unlock (so background refresh can use the token
/// later) and never copied to another device or into backups: a new phone
/// means signing in again, which beats a token travelling around.
struct KeychainStore: SecretStore {
	let service: String

	struct Failure: Error, CustomStringConvertible {
		let status: OSStatus
		var description: String { "Keychain error \(status)" }
	}

	func data(for key: String) throws -> Data? {
		var query = baseQuery(for: key)
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: CFTypeRef?
		let status = SecItemCopyMatching(query as CFDictionary, &result)
		switch status {
		case errSecSuccess: return result as? Data
		case errSecItemNotFound: return nil
		default: throw Failure(status: status)
		}
	}

	func setData(_ data: Data?, for key: String) throws {
		let query = baseQuery(for: key)
		guard let data else {
			let status = SecItemDelete(query as CFDictionary)
			guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
			return
		}
		let attributes: [String: Any] = [
			kSecValueData as String: data,
			kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
		]
		var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
		if status == errSecItemNotFound {
			status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
		}
		guard status == errSecSuccess else { throw Failure(status: status) }
	}

	private func baseQuery(for key: String) -> [String: Any] {
		[
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: key,
		]
	}
}
