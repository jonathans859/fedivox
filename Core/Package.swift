// swift-tools-version: 6.0
// Platform-neutral core of the app: builds and tests with plain SwiftPM on
// Windows, Linux and macOS (see CLAUDE.md). Nothing Apple-only goes in here.
// Target names describe what the code does, not the app's name, so a rename
// never ripples through the imports.
import PackageDescription

let package = Package(
	name: "Core",
	platforms: [
		.iOS(.v18),
		.macOS(.v15),
	],
	products: [
		.library(name: "MastodonAPI", targets: ["MastodonAPI"]),
		.library(name: "ClientModel", targets: ["ClientModel"]),
	],
	targets: [
		.target(name: "MastodonAPI"),
		.target(name: "ClientModel", dependencies: ["MastodonAPI"]),
		// Shared by the test targets; never part of the app.
		.target(
			name: "TestFixtures",
			dependencies: ["MastodonAPI"],
			path: "Tests/TestFixtures",
			resources: [.copy("Fixtures")]
		),
		.testTarget(name: "MastodonAPITests", dependencies: ["MastodonAPI", "TestFixtures"]),
		.testTarget(name: "ClientModelTests", dependencies: ["ClientModel", "TestFixtures"]),
	]
)
