import Foundation
import Testing
@testable import ClientModel

@Suite struct RenderMemoTests {
	private let noon = Date(timeIntervalSince1970: 1_797_323_878)

	private func context(_ settings: TextSettings = .default, minutesLater: Double = 0, templates: PostTemplates? = nil) -> RenderContext {
		RenderContext(settings: settings, now: noon.addingTimeInterval(minutesLater * 60), templates: templates)
	}

	/// Counts how often a text is really rendered.
	private final class Renderer {
		private(set) var runs = 0
		let memo = RenderMemo<String, String>()

		func text(_ source: String, id: String = "1", in context: RenderContext) -> String {
			memo.value(for: source, id: id, in: context) {
				runs += 1
				return source.uppercased()
			}
		}
	}

	@Test func rendersAnItemOnce() {
		let renderer = Renderer()
		#expect(renderer.text("hello", in: context()) == "HELLO")
		#expect(renderer.text("hello", in: context()) == "HELLO")
		#expect(renderer.runs == 1)
	}

	@Test func keepsItemsApart() {
		let renderer = Renderer()
		#expect(renderer.text("one", id: "1", in: context()) == "ONE")
		#expect(renderer.text("two", id: "2", in: context()) == "TWO")
		#expect(renderer.text("one", id: "1", in: context()) == "ONE")
		#expect(renderer.runs == 2)
	}

	@Test func rendersAgainWhenTheItemChanged() {
		let renderer = Renderer()
		_ = renderer.text("hello", in: context())
		#expect(renderer.text("edited", in: context()) == "EDITED")
		#expect(renderer.text("edited", in: context()) == "EDITED")
		#expect(renderer.runs == 2)
	}

	@Test func rendersAgainWhenTheClockMovedOn() {
		let renderer = Renderer()
		_ = renderer.text("hello", in: context())
		_ = renderer.text("hello", in: context(minutesLater: 5))
		_ = renderer.text("hello", in: context(minutesLater: 5))
		#expect(renderer.runs == 2)
	}

	@Test func rendersAgainWhenTheSettingsChanged() {
		let renderer = Renderer()
		_ = renderer.text("hello", in: context())
		_ = renderer.text("hello", in: context(TextSettings(timeFormat: .absolute)))
		#expect(renderer.runs == 2)
	}

	@Test func rendersAgainWhenATemplateChanged() {
		let renderer = Renderer()
		_ = renderer.text("hello", in: context(templates: .default))
		_ = renderer.text("hello", in: context(templates: .default))
		#expect(renderer.runs == 1)
		_ = renderer.text("hello", in: context(templates: PostTemplates([.post: .written("{{ author }}")])))
		#expect(renderer.runs == 2)
	}
}
