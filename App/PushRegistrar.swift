import ClientModel
import UIKit
import UserNotifications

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
		UNUserNotificationCenter.current().delegate = self
		return true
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

	/// Opening a notification goes to the Notifications tab.
	nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
		await MainActor.run {
			services.pendingTab = AppTab.notifications.id
		}
	}
}
