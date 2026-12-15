import ClientModel
import SwiftUI

/// Composition root. The only place allowed to create app-wide services.
@main
struct MainApp: App {
	@State private var services = AppServices()

	var body: some Scene {
		WindowGroup {
			RootView(services: services)
		}
	}
}
