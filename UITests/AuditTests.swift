import XCTest

/// Opens every screen in the demo mode (sample data, no server) and audits
/// it: contrast, Dynamic Type, labels, hit areas.
@MainActor
final class AuditTests: XCTestCase {
	override func setUp() {
		continueAfterFailure = false
	}

	func testEveryScreen() throws {
		let audit = AccessibilityAudit()
		let app = XCUIApplication()
		app.launchArguments = ["-demo"]
		app.launch()

		let post = app.descendants(matching: .any).matching(identifier: "post").firstMatch
		XCTAssertTrue(post.waitForExistence(timeout: 10), "The timeline shows posts")
		try audit.run(on: app, screen: "Timeline")

		post.tap()
		let current = app.descendants(matching: .any).matching(identifier: "currentPost").firstMatch
		XCTAssertTrue(current.waitForExistence(timeout: 10), "The thread opens")
		try audit.run(on: app, screen: "Thread")
		current.tap()
		let author = app.descendants(matching: .any).matching(identifier: "author").firstMatch
		XCTAssertTrue(author.waitForExistence(timeout: 10), "The post screen opens")
		try audit.run(on: app, screen: "Post")

		let boosts = app.descendants(matching: .any).matching(identifier: "boosts").firstMatch
		if boosts.waitForExistence(timeout: 5), boosts.isHittable {
			boosts.tap()
			XCTAssertTrue(app.navigationBars["Boosted by"].waitForExistence(timeout: 10), "The boosts list opens")
			try audit.run(on: app, screen: "Boosted by")
			app.navigationBars.buttons.firstMatch.tap()
		}

		XCTAssertTrue(author.waitForExistence(timeout: 10))
		author.tap()
		let name = app.descendants(matching: .any).matching(identifier: "profileName").firstMatch
		XCTAssertTrue(name.waitForExistence(timeout: 10), "The profile opens")
		try audit.run(on: app, screen: "Profile")

		app.descendants(matching: .any)["tab:notifications"].tap()
		let notification = app.descendants(matching: .any).matching(identifier: "post").firstMatch
		XCTAssertTrue(app.navigationBars["Notifications"].waitForExistence(timeout: 10), "The notifications tab opens")
		XCTAssertTrue(notification.waitForExistence(timeout: 10), "Notifications show")
		try audit.run(on: app, screen: "Notifications")

		app.descendants(matching: .any)["tab:timelines"].tap()
		XCTAssertTrue(app.navigationBars["Timelines"].waitForExistence(timeout: 10), "The timelines tab opens")
		XCTAssertTrue(app.buttons["Friends"].waitForExistence(timeout: 10), "Lists load")
		try audit.run(on: app, screen: "Timelines")
		app.buttons["Bookmarks"].tap()
		XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "post").firstMatch.waitForExistence(timeout: 10), "Bookmarks show")
		try audit.run(on: app, screen: "Bookmarks")

		app.descendants(matching: .any)["tab:settings"].tap()
		XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10), "The settings tab opens")
		try audit.run(on: app, screen: "Settings")

		audit.assertClean()
	}

	func testSignIn() throws {
		let audit = AccessibilityAudit()
		let app = XCUIApplication()
		app.launchArguments = ["-demo-signed-out"]
		app.launch()
		let server = app.descendants(matching: .any).matching(identifier: "server").firstMatch
		let found = server.waitForExistence(timeout: 10)
		audit.saveScreenshot(of: app, named: "Sign in")
		XCTAssertTrue(found, "The sign-in screen shows")
		try audit.run(on: app, screen: "Sign in")
		audit.assertClean()
	}
}
