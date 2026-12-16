import ClientModel
import UIKit
import UserNotifications
import WebPush

/// Asks for permission to notify and gets this device's push token from
/// Apple. The token arrives through the app delegate.
@MainActor
final class PushRegistrar {
	private var waiting: [CheckedContinuation<String, Error>] = []

	/// The device token in hex. Asks for permission the first time; throws
	/// `PushPermissionDenied` when it isn't given.
	func deviceToken() async throws -> String {
		let center = UNUserNotificationCenter.current()
		switch await center.notificationSettings().authorizationStatus {
		case .notDetermined:
			guard try await center.requestAuthorization(options: [.alert, .sound, .badge]) else {
				throw PushPermissionDenied()
			}
		case .denied:
			throw PushPermissionDenied()
		default:
			break
		}
		return try await withCheckedThrowingContinuation { continuation in
			waiting.append(continuation)
			UIApplication.shared.registerForRemoteNotifications()
		}
	}

	func received(_ token: Data) {
		let hex = token.map { String(format: "%02x", $0) }.joined()
		let continuations = waiting
		waiting = []
		continuations.forEach { $0.resume(returning: hex) }
	}

	func failed(_ error: Error) {
		let continuations = waiting
		waiting = []
		continuations.forEach { $0.resume(throwing: error) }
	}
}

/// Composition root: builds the app's services, and gets what only an app
/// delegate gets (the push token, notifications being opened).
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
	let services = AppServices()

	func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
		let center = UNUserNotificationCenter.current()
		center.delegate = self
		center.setNotificationCategories(Self.categories)
		return true
	}

	/// The actions push notifications offer, by the category the extension
	/// gives them. Each asks for Face ID or the passcode on a locked phone:
	/// they post or follow in your name.
	private static var categories: Set<UNNotificationCategory> {
		typealias ID = NotificationReaction.ID
		func action(_ id: String, _ title: String, _ symbol: String, destructive: Bool = false) -> UNNotificationAction {
			UNNotificationAction(
				identifier: id,
				title: title,
				options: destructive ? [.authenticationRequired, .destructive] : [.authenticationRequired],
				icon: UNNotificationActionIcon(systemImageName: symbol)
			)
		}
		let reply = UNTextInputNotificationAction(
			identifier: ID.reply,
			title: "Reply",
			options: [.authenticationRequired],
			icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"),
			textInputButtonTitle: "Send",
			textInputPlaceholder: "Your reply"
		)
		return [
			UNNotificationCategory(
				identifier: MastodonPush.Category.post,
				actions: [reply, action(ID.favourite, "Favourite", "star"), action(ID.boost, "Boost", "arrow.2.squarepath")],
				intentIdentifiers: []
			),
			UNNotificationCategory(
				identifier: MastodonPush.Category.follow,
				actions: [action(ID.followBack, "Follow back", "person.badge.plus")],
				intentIdentifiers: []
			),
			UNNotificationCategory(
				identifier: MastodonPush.Category.followRequest,
				actions: [action(ID.accept, "Accept", "checkmark"), action(ID.decline, "Decline", "xmark", destructive: true)],
				intentIdentifiers: []
			),
		]
	}

	func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
		services.pushRegistrar.received(deviceToken)
	}

	func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
		services.pushRegistrar.failed(error)
	}

	/// Notifications show while the app is open too.
	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
		[.banner, .list, .sound]
	}

	/// Opening a notification goes to the Notifications tab; its actions
	/// run here, in the background.
	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
		let action = response.actionIdentifier
		let text = (response as? UNTextInputNotificationResponse)?.userText
		let info = response.notification.request.content.userInfo
		await respond(
			action: action,
			text: text,
			notificationID: info["notification_id"] as? String,
			subscriptionID: info["subscription_id"] as? String
		)
	}

	private func respond(action: String, text: String?, notificationID: String?, subscriptionID: String?) async {
		guard let reaction = NotificationReaction(actionIdentifier: action, text: text) else {
			if action == UNNotificationDefaultActionIdentifier {
				// Opens on the account it was for.
				if let account = services.account(forPushSubscription: subscriptionID), account.id != services.accounts.current?.id {
					try? services.accounts.switchTo(account.id)
				}
				services.pendingTab = AppTab.notifications.id
			}
			return
		}
		guard let notificationID, let account = services.account(forPushSubscription: subscriptionID) else {
			return
		}
		do {
			try await NotificationReactions.perform(
				reaction,
				notificationID: notificationID,
				client: account.client(transport: services.transport, userAgent: services.userAgent),
				ownAcct: account.username
			)
		} catch {
			// The only way to tell someone who acted from a notification.
			let content = UNMutableNotificationContent()
			content.title = reaction.failureTitle
			content.body = (error as? ReactionFailed)?.message ?? "Try again in the app."
			try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
		}
	}
}
