import XCTest

/// Accessibility audit findings collected across the screens of one test.
///
/// The audit normally fails at the first screen with an issue, so one run
/// would show one problem. This prints each issue with its element and
/// asserts once at the end. With no Mac to open the result bundle on, the CI
/// log is the only place to read them.
@MainActor
final class AccessibilityAudit {
	private(set) var issues: [String] = []

	func run(on app: XCUIApplication, screen: String) throws {
		// Let pushes finish animating: mid-move elements read as clipped.
		Thread.sleep(forTimeInterval: 1.5)
		saveScreenshot(of: app, named: screen)
		let barFrames = app.navigationBars.allElementsBoundByIndex.map(\.frame)
		// The tab bar's band, from the top of the tabs (less a little for
		// the badge above the icon) down. The tabs are buttons, as the test
		// itself finds them; without them, the bottom of the window.
		let tabTops = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab:'"))
			.allElementsBoundByIndex.map(\.frame.minY)
		let tabBarTop = (tabTops.min() ?? app.windows.firstMatch.frame.maxY - 110) - 16
		print("AUDIT-INFO [\(screen)] \(tabTops.count) tabs, bar from y=\(tabBarTop)")
		try app.performAccessibilityAudit { issue in
			let element = issue.element.map {
				"type \($0.elementType.rawValue) \"\($0.label)\" id=\"\($0.identifier)\" frame=\($0.frame)"
			} ?? "no element"
			let line = "AUDIT [\(screen)] \(issue.compactDescription) | \(issue.detailedDescription) | \(element)"
			// Accepted: navigation bar buttons don't grow with Dynamic Type.
			// That's system behaviour; the Large Content Viewer covers them.
			if issue.auditType == .dynamicType, let found = issue.element, found.elementType == .button,
				barFrames.contains(where: { $0.contains(CGPoint(x: found.frame.midX, y: found.frame.midY)) }) {
				print("AUDIT-ACCEPTED " + line)
				return true
			}
			// Accepted: the tab bar stops growing at Extra Extra Extra Large,
			// like the system's; the Large Content Viewer covers it too.
			if issue.auditType == .dynamicType, let found = issue.element, found.frame.midY >= tabBarTop {
				print("AUDIT-ACCEPTED " + line)
				return true
			}
			print(line)
			self.issues.append(line)
			return true
		}
	}

	func assertClean(file: StaticString = #filePath, line: UInt = #line) {
		XCTAssertEqual(issues, [], "Accessibility audit issues", file: file, line: line)
	}

	/// Saves the screen where CI uploads it, to look at the drawing without a
	/// Mac. `TEST_RUNNER_SCREENSHOT_DIR` reaches the test as `SCREENSHOT_DIR`.
	func saveScreenshot(of app: XCUIApplication, named name: String) {
		guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
		let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
		try? app.screenshot().pngRepresentation.write(to: url)
	}
}
