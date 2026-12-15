import Testing
@testable import ClientModel

@Test func displayNameIsNotEmpty() {
	#expect(!AppInfo.displayName.isEmpty)
}
