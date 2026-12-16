import ClientModel
import SwiftUI

/// The app. Its services are built by the app delegate, the composition
/// root, which also receives the push token.
@main
struct MainApp: App {
	@UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

	var body: some Scene {
		WindowGroup {
			RootView(services: appDelegate.services)
		}
	}
}
