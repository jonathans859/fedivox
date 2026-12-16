import Foundation
import MastodonAPI
import Synchronization
import TestFixtures
import Testing
@testable import ClientModel

@Suite struct ComposeTokenTests {
	@Test func findsTheMentionAtTheCursor() {
		let text = "Hi @ann"
		let token = ComposeToken.at(text.count, in: text)
		#expect(token == ComposeToken(kind: .mention, start: 3, end: 7, query: "ann"))
	}

	@Test func findsARemoteHandleBeingTyped() {
		let text = "@ann@exa"
		#expect(ComposeToken.at(text.count, in: text)?.query == "ann@exa")
	}

	@Test func takesTheWholeWordWhenTheCursorIsInside() {
		let token = ComposeToken.at(6, in: "Hi #swiftui rocks")
		#expect(token?.kind == .hashtag)
		#expect(token?.query == "swiftui")
		#expect(token?.end == 11)
	}

	@Test func ignoresWhatIsNotATag() {
		#expect(ComposeToken.at(4, in: "Hi @") == nil)
		#expect(ComposeToken.at(15, in: "mail me@home.ex") == nil)
		#expect(ComposeToken.at(8, in: "Hi @ann ") == nil)
		#expect(ComposeToken.at(7, in: "Price #") == nil)
		#expect(ComposeToken.at(9, in: "Hi @an!n") == nil)
	}

	@Test func startsAfterABracket() {
		#expect(ComposeToken.at(5, in: "(#swi")?.query == "swi")
	}
}

@MainActor
@Suite struct ComposeSuggestionTests {
	private func model(_ text: String) -> ComposeModel {
		let model = ComposeModel(ownAcct: "me", services: ComposeModel.Services(
			publish: { _, _ in throw MastodonError.offline },
			limits: { throw MastodonError.offline },
			suggest: { kind, query in
				kind == .mention
					? [ComposeSuggestion(insertion: "@\(query)a@example.social", label: "Anna, @\(query)a@example.social")]
					: [ComposeSuggestion(insertion: "#\(query)ui", label: "#\(query)ui")]
			}
		))
		model.text = text
		model.suggestionDelay = .zero
		return model
	}

	private func settle(_ model: ComposeModel) async {
		for _ in 0..<50 where model.suggestions.isEmpty {
			await Task.yield()
			try? await Task.sleep(for: .milliseconds(5))
		}
	}

	@Test func suggestsAndReplacesTheWord() async {
		let model = model("Hi @ann")
		model.cursorMoved(to: 7)
		await settle(model)
		#expect(model.suggestions.map(\.insertion) == ["@anna@example.social"])
		let cursor = model.accept(model.suggestions[0])
		#expect(model.text == "Hi @anna@example.social ")
		#expect(cursor == model.text.count)
		#expect(model.suggestions.isEmpty)
	}

	@Test func keepsTheRestOfTheText() async {
		let model = model("Hi #swift rocks")
		model.cursorMoved(to: 6)
		await settle(model)
		model.accept(model.suggestions[0])
		#expect(model.text == "Hi #swiftui rocks")
	}

	@Test func clearsWhenTheCursorLeavesTheWord() async {
		let model = model("Hi @ann ")
		model.cursorMoved(to: 7)
		await settle(model)
		#expect(!model.suggestions.isEmpty)
		model.cursorMoved(to: 8)
		#expect(model.suggestions.isEmpty)
	}
}

@MainActor
@Suite struct QuoteTests {
	private func status(_ approval: String?) throws -> Status {
		var json = try JSONSerialization.jsonObject(with: TestFixtures.data("status")) as? [String: Any] ?? [:]
		json["quote_approval"] = approval.map { ["automatic": ["public"], "manual": [], "current_user": $0] }
		return try MastodonJSON.decoder().decode(Status.self, from: JSONSerialization.data(withJSONObject: json))
	}

	@Test func readsWhetherYouMayQuote() throws {
		#expect(try status("automatic").quotePermission == .automatic)
		#expect(try status("manual").quotePermission == .manual)
		#expect(try status("denied").quotePermission == .none)
		#expect(try status(nil).quotePermission == .none)
	}

	@Test func sendsTheQuotedPost() async throws {
		let quoted = try status("manual")
		let sent = Mutex<NewPost?>(nil)
		let model = ComposeModel(quoting: quoted, ownAcct: "me", services: ComposeModel.Services(
			publish: { post, _ in
				sent.withLock { $0 = post }
				return quoted
			},
			limits: { throw MastodonError.offline }
		))
		#expect(model.title.hasPrefix("Quote "))
		#expect(model.quoteNote?.contains("approves quotes first") == true)
		model.text = "Look at this"
		_ = await model.send()
		#expect(sent.withLock { $0 }?.quotedStatusID == quoted.id)
	}
}
