import Foundation
import MastodonAPI
import Testing
@testable import ClientModel

@MainActor
@Suite(.serialized) struct TimelineLayoutTests {
	private func freshDefaults() throws -> UserDefaults {
		let defaults = try #require(UserDefaults(suiteName: "TimelineLayoutTests"))
		defaults.removePersistentDomain(forName: "TimelineLayoutTests")
		return defaults
	}

	private let friends = MastodonList(id: "42", title: "Friends")
	private let swift = Tag(name: "swift", url: nil)

	@Test func startsWithHomeNotificationsAndSearchAsTabs() throws {
		let layout = TimelineLayout(accountID: "1", defaults: try freshDefaults())
		#expect(layout.timelines == TimelineLayout.fixed)
		#expect(layout.tabBar == [.home, .notifications, .search, .timelines, .profile, .settings])
	}

	@Test func anOlderLayoutGainsSearchAsATab() throws {
		struct Old: Codable {
			var timelines: [AppTab]
			var tabs: [String]
		}
		let defaults = try freshDefaults()
		let old = Old(timelines: TimelineLayout.fixed.filter { $0 != .search }, tabs: ["home", "local"])
		defaults.set(try JSONEncoder().encode(old), forKey: "timelineLayout.1")
		let layout = TimelineLayout(accountID: "1", defaults: defaults)
		#expect(layout.timelines.last == .search)
		#expect(layout.tabBar == [.home, .local, .search] + AppTab.trailing)
	}

	@Test func theTabBarFollowsTheOrder() throws {
		let layout = TimelineLayout(accountID: "1", defaults: try freshDefaults())
		layout.toggleTab(.local)
		#expect(layout.move(.local, by: -1) == 7)
		#expect(layout.move(.local, by: -1) == 6)
		#expect(layout.move(.local, by: -1) == 5)
		#expect(layout.move(.local, by: -1) == 4)
		#expect(layout.move(.local, by: -1) == 3)
		#expect(layout.move(.notifications, by: 1) == 3)
		#expect(layout.tabBar == [.home, .local, .notifications, .search] + AppTab.trailing)
		#expect(layout.move(.home, by: -1) == nil)
	}

	@Test func eachAccountHasItsOwn() throws {
		let defaults = try freshDefaults()
		TimelineLayout(accountID: "1", defaults: defaults).toggleTab(.notifications)
		#expect(TimelineLayout(accountID: "1", defaults: defaults).tabBar == [.home, .search] + AppTab.trailing)
		#expect(TimelineLayout(accountID: "2", defaults: defaults).tabBar == [.home, .notifications, .search] + AppTab.trailing)
	}

	@Test func listsAndHashtagsComeAndGo() throws {
		let defaults = try freshDefaults()
		let layout = TimelineLayout(accountID: "1", defaults: defaults)
		layout.update(lists: [friends], hashtags: [swift])
		#expect(layout.timelines.suffix(2) == [.list(friends), .hashtag("swift")])
		layout.toggleTab(.list(friends))
		layout.move(.list(friends), by: 1)
		layout.update(lists: [MastodonList(id: "42", title: "Close friends")], hashtags: [swift])
		#expect(layout.timelines.last?.title == "Close friends")
		#expect(layout.tabBar.map(\.id).contains("list:42"))
		layout.update(lists: [], hashtags: [swift])
		#expect(!layout.timelines.contains { $0.id == "list:42" })
		#expect(layout.tabBar == [.home, .notifications, .search] + AppTab.trailing)
		#expect(TimelineLayout(accountID: "1", defaults: defaults).timelines.last == .hashtag("swift"))
	}

	@Test func dragsLikeAList() throws {
		let layout = TimelineLayout(accountID: "1", defaults: try freshDefaults())
		layout.move(fromOffsets: IndexSet(integer: 8), toOffset: 0)
		#expect(layout.timelines.first == .federated)
		layout.move(fromOffsets: IndexSet(integer: 0), toOffset: 9)
		#expect(layout.timelines.last == .federated)
	}
}
