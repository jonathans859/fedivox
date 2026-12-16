import Foundation
import MastodonAPI
import Testing
@testable import ClientModel

@MainActor
struct FilteringTests {
	let now = Date(timeIntervalSince1970: 1_800_000_000)

	func result(_ id: String, _ title: String, _ action: FilterAction, _ context: [FilterContext], expires: Date? = nil) -> FilterResult {
		FilterResult(filter: FilterSummary(id: id, title: title, context: context, expiresAt: expires, filterAction: action))
	}

	@Test func appliesOnlyWhereTheContextMatches() {
		let spoilers = result("1", "Spoilers", .hide, [.home])
		#expect(FilterVerdict([spoilers], in: .home, now: now) == .hide)
		#expect(FilterVerdict([spoilers], in: .public, now: now) == .show)
		#expect(FilterVerdict([spoilers], in: nil, now: now) == .show)
	}

	@Test func hidingWinsAndWarningsNameTheFilters() {
		let a = result("1", "Spoilers", .warn, [.home])
		let b = result("2", "Politics", .warn, [.home])
		#expect(FilterVerdict([a, b], in: .home, now: now) == .warn("Spoilers and Politics"))
		#expect(FilterVerdict([a, b, result("3", "Ads", .hide, [.home])], in: .home, now: now) == .hide)
		#expect(FilterVerdict([result("4", "Pictures", .blur, [.home])], in: .home, now: now) == .show)
	}

	@Test func expiredFiltersDontApply() {
		let old = result("1", "Spoilers", .hide, [.home], expires: now.addingTimeInterval(-60))
		let current = result("1", "Spoilers", .hide, [.home], expires: now.addingTimeInterval(60))
		#expect(FilterVerdict([old], in: .home, now: now) == .show)
		#expect(FilterVerdict([current], in: .home, now: now) == .hide)
	}

	@Test func editorChecksAndBuildsTheDraft() {
		let editor = FilterEditor()
		#expect(editor.invalidReason == "Give the filter a name.")
		editor.title = " Spoilers "
		#expect(editor.invalidReason == "Add at least one word or phrase.")
		editor.addKeyword("finale")
		editor.addKeyword("Finale")
		editor.addKeyword("  ")
		#expect(editor.keywords.map(\.text) == ["finale"])
		editor.contexts = []
		#expect(editor.invalidReason == "Choose at least one place to filter.")
		editor.contexts = [.thread, .home]
		#expect(editor.invalidReason == nil)
		#expect(!editor.expiryChoices.contains(.keep))
		let draft = editor.draft
		#expect(draft.title == "Spoilers")
		#expect(draft.context == [.home, .thread])
		#expect(draft.changesExpiry)
		#expect(draft.expiresIn == nil)
	}

	@Test func editingRemovesKeywordsByID() {
		let filter = Filter(id: "12", title: "Spoilers", context: [.home], filterAction: .hide, keywords: [
			FilterKeyword(id: "30", keyword: "finale", wholeWord: true),
			FilterKeyword(id: "31", keyword: "ending", wholeWord: false),
		])
		let editor = FilterEditor(editing: filter)
		#expect(editor.expiry == .keep)
		#expect(editor.expiryChoices.first == .keep)
		if let ending = editor.keywords.last {
			editor.removeKeyword(ending.id)
		}
		editor.expiry = .day1
		let draft = editor.draft
		#expect(draft.keywords.map(\.id) == ["30"])
		#expect(draft.removedKeywordIDs == ["31"])
		#expect(draft.expiresIn == 86400)
	}

	@Test func managerSavesAndDeletes() async {
		let stored = Filter(id: "12", title: "Spoilers", context: [.home], filterAction: .hide, keywords: [])
		let manager = FilterManager(services: .init(
			load: { [stored] },
			create: { draft in Filter(id: "13", title: draft.title, context: draft.context, filterAction: draft.action) },
			update: { id, draft in Filter(id: id, title: draft.title, context: draft.context, filterAction: draft.action) },
			delete: { id in if id == "12" { throw MastodonError.notFound } }
		), now: { [now] in now })
		await manager.load()
		#expect(manager.filters.map(\.id) == ["12"])
		let editor = FilterEditor()
		editor.title = "Ads"
		editor.addKeyword("sponsored")
		#expect(await manager.save(editor) == nil)
		#expect(manager.filters.map(\.title) == ["Spoilers", "Ads"])
		#expect(await manager.delete(stored)?.hasPrefix("Couldn't delete Spoilers.") == true)
		#expect(manager.filters.count == 2)
		#expect(manager.summary(of: stored) == "Hidden completely in home and lists, 0 keywords")
	}
}
