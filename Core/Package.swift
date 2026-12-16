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
		.library(name: "WebPush", targets: ["WebPush"]),
	],
	dependencies: [
		// Only on Linux, so CI tests Web Push decryption; Apple platforms use
		// CryptoKit, and swift-crypto doesn't build on Windows x86_64, where
		// those tests are compiled out.
		.package(url: "https://github.com/apple/swift-crypto.git", from: "5.0.0"),
	],
	targets: [
		.target(name: "MastodonAPI"),
		.target(name: "ClientModel", dependencies: ["MastodonAPI"]),
		// Decrypts pushes in the notification service extension, so it stays
		// small: Foundation and crypto only.
		.target(
			name: "WebPush",
			dependencies: [.product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))]
		),
		// Shared by the test targets; never part of the app.
		.target(
			name: "TestFixtures",
			dependencies: ["MastodonAPI"],
			path: "Tests/TestFixtures",
			resources: [.copy("Fixtures")]
		),
		.testTarget(name: "MastodonAPITests", dependencies: ["MastodonAPI", "TestFixtures"]),
		.testTarget(name: "ClientModelTests", dependencies: ["ClientModel", "TestFixtures"]),
		.testTarget(name: "WebPushTests", dependencies: ["WebPush"]),
	]
)
