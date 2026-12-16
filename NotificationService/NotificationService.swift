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
		if let message = decrypt(request.content.userInfo) {
			content.title = message.title
			content.body = message.body
			content.threadIdentifier = message.notificationType
			content.userInfo = ["notification_id": message.notificationID, "notification_type": message.notificationType]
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

	private func decrypt(_ userInfo: [AnyHashable: Any]) -> MastodonPush? {
		guard let push = RelayedPush(userInfo: userInfo),
			let id = push.subscriptionID,
			let keys = PushKeychain.keys(for: id),
			let plaintext = try? WebPushDecryption.decrypt(push.body, encoding: push.encoding, serverKey: push.serverKey, salt: push.salt, keys: keys) else {
			return nil
		}
		return try? MastodonPush.decode(plaintext)
	}
}
