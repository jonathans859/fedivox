import UserNotifications
import WebPush

/// Decrypts each push the relay forwards and shows Mastodon's own text:
/// "Amet favourited your post", then the post. The relay can't read it;
/// only this device has the keys (see PushKeychain).
final class NotificationService: UNNotificationServiceExtension {
	private var contentHandler: ((UNNotificationContent) -> Void)?
	private var fallback: UNMutableNotificationContent?

	override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
		let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
		// What shows if decrypting fails or takes too long.
		content.body = "Open the app to read it."
		self.contentHandler = contentHandler
		self.fallback = content
		let push = RelayedPush(userInfo: request.content.userInfo)
		if let push, let message = decrypt(push) {
			content.title = message.title
			content.body = message.body
			content.threadIdentifier = message.notificationType
			// The actions it offers: reply, favourite and boost for posts,
			// follow back, accept or decline (registered by the app).
			content.categoryIdentifier = message.category ?? ""
			content.sound = Self.sound(for: message.notificationType)
			content.userInfo = [
				"notification_id": message.notificationID,
				"notification_type": message.notificationType,
				"subscription_id": push.subscriptionID ?? "",
			]
		}
		contentHandler(content)
		self.contentHandler = nil
	}

	override func serviceExtensionTimeWillExpire() {
		if let contentHandler, let fallback {
			contentHandler(fallback)
		}
		contentHandler = nil
	}

	/// The sound picked for this kind in Settings.
	private static func sound(for kind: String) -> UNNotificationSound? {
		let sound = PushKeychain.soundChoices().sound(for: kind)
		if sound == .silent {
			return nil
		}
		guard let file = sound.fileName else {
			return .default
		}
		return UNNotificationSound(named: UNNotificationSoundName(file))
	}

	private func decrypt(_ push: RelayedPush) -> MastodonPush? {
		guard let id = push.subscriptionID,
			let keys = PushKeychain.keys(for: id),
			let plaintext = try? WebPushDecryption.decrypt(push.body, encoding: push.encoding, serverKey: push.serverKey, salt: push.salt, keys: keys) else {
			return nil
		}
		return try? MastodonPush.decode(plaintext)
	}
}
