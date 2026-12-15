import ClientModel
import SwiftUI

/// Composition root. The only place allowed to create app-wide services.
@main
struct MainApp: App {
	var body: some Scene {
		WindowGroup {
			RootView()
		}
	}
}
