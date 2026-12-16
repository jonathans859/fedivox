import Foundation
import Security
import WebPush

/// Web Push keys, one set per subscription id, in the Keychain group the
/// app and its notification extension share. Readable after the first
/// unlock, so a push arriving on a locked phone still decrypts; never
/// copied to another device or into backups.
enum PushKeychain {
	private static let service = "push-keys"

	/// `<team>.com.jonathan859.fedivox.shared`, from the Info.plist, where
	/// the build fills in the team.
	private static var accessGroup: String? {
		let group = Bundle.main.object(forInfoDictionaryKey: "SharedKeychainGroup") as? String
		return group?.isEmpty == false && group?.hasPrefix("$(") == false ? group : nil
	}

	static func keys(for id: String) -> WebPushKeys? {
		var query = baseQuery(for: id)
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
			return nil
		}
		return try? JSONDecoder().decode(WebPushKeys.self, from: data)
	}

	static func save(_ keys: WebPushKeys, for id: String) throws {
		remove(id)
		var item = baseQuery(for: id)
		item[kSecValueData as String] = try JSONEncoder().encode(keys)
		item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		let status = SecItemAdd(item as CFDictionary, nil)
		guard status == errSecSuccess else {
			throw KeychainFailure(status: status)
		}
	}

	static func remove(_ id: String) {
		SecItemDelete(baseQuery(for: id) as CFDictionary)
	}

	/// The sound per kind of notification. Not a secret, but the Keychain
	/// group is the one place the extension and the app both read.
	static func soundChoices() -> PushSoundChoices {
		var query = baseQuery(for: soundsAccount, service: settingsService)
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: CFTypeRef?
		guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
			return PushSoundChoices()
		}
		return (try? JSONDecoder().decode(PushSoundChoices.self, from: data)) ?? PushSoundChoices()
	}

	static func save(_ choices: PushSoundChoices) throws {
		let query = baseQuery(for: soundsAccount, service: settingsService)
		SecItemDelete(query as CFDictionary)
		var item = query
		item[kSecValueData as String] = try JSONEncoder().encode(choices)
		item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		let status = SecItemAdd(item as CFDictionary, nil)
		guard status == errSecSuccess else {
			throw KeychainFailure(status: status)
		}
	}

	private static let settingsService = "push-settings"
	private static let soundsAccount = "sounds"

	private static func baseQuery(for id: String, service: String = service) -> [String: Any] {
		var query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: id,
		]
		if let accessGroup {
			query[kSecAttrAccessGroup as String] = accessGroup
		}
		return query
	}

	struct KeychainFailure: Error, CustomStringConvertible {
		let status: OSStatus
		var description: String { "Keychain error \(status)" }
	}
}
