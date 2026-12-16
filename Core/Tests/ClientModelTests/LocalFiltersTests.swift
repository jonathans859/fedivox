import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
struct LocalFiltersTests {
	private func defaults() -> UserDefaults {
		let name = "LocalFiltersTests-\(UUID().uuidString)"
		let defaults = UserDefaults(suiteName: name) ?? .standard
		defaults.removePersistentDomain(forName: name)
		return defaults
	}

	private func status(_ html: String, spoiler: String = "") throws -> Status {
		var json = try JSONSerialization.jsonObject(with: TestFixtures.data("status")) as? [String: Any] ?? [:]
		json["content"] = html
		json["spoiler_text"] = spoiler
		json["id"] = UUID().uuidString
		json["reblog"] = NSNull()
		return try MastodonJSON.decoder().decode(Status.self, from: JSONSerialization.data(withJSONObject: json))
	}

	@Test func matchesWholeWordsAndParts() {
		let cat = FilterKeyword(id: "1", keyword: "Cat", wholeWord: true)
		#expect(LocalFilters.text("A cat sat.", contains: cat))
		#expect(LocalFilters.text("#cat", contains: cat))
		#expect(!LocalFilters.text("A category", contains: cat))
		#expect(!LocalFilters.text("cat_pics", contains: cat))
		#expect(LocalFilters.text("A category", contains: FilterKeyword(id: "2", keyword: "cat", wholeWord: false)))
		#expect(LocalFilters.text("C++ is fun", contains: FilterKeyword(id: "3", keyword: "c++", wholeWord: true)))
	}

	@Test func savesEditsAndApplies() async throws {
		let store = defaults()
		let local = LocalFilters(defaults: store, now: { Date(timeIntervalSince1970: 1_800_000_000) })
		let manager = FilterManager(services: local.services)
		await manager.load()
		let editor = FilterEditor()
		editor.title = "Spoilers"
		editor.addKeyword("finale")
		#expect(await manager.save(editor) == nil)
		let saved = try #require(local.filters.first)
		#expect(saved.id.hasPrefix("local-"))
		#expect(LocalFilters(defaults: store).filters == local.filters)

		let post = try status("<p>The finale was great</p>")
		let results = local.results(for: post)
		#expect(results.map(\.filter.title) == ["Spoilers"])
		#expect(FilterVerdict(results, in: .home, now: Date(timeIntervalSince1970: 1_800_000_000)) == .warn("Spoilers"))
		#expect(local.results(for: try status("<p>Nothing</p>", spoiler: "FINALE talk")).count == 1)

		let change = FilterEditor(editing: saved)
		change.action = .hide
		#expect(await manager.save(change) == nil)
		#expect(local.filters.count == 1)
		#expect(local.results(for: post).first?.filter.filterAction == .hide)
		#expect(await manager.delete(saved) == nil)
		#expect(local.filters.isEmpty)
		#expect(local.results(for: post).isEmpty)
	}
}
