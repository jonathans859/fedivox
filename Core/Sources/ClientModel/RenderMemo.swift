import Foundation

/// Remembers what was rendered for each item of a list (a post's VoiceOver
/// label, what its row shows), so drawing the list again doesn't render every
/// text again. A list is redrawn far more often than its texts change: each
/// time VoiceOver moves to another row, for one.
///
/// A text is rendered again when its item changed (an edit, a new count) or
/// when what it's read against did: the settings, the templates, the clock
/// that "4 minutes ago" counts from. The device's locale and time zone aren't
/// watched; a change there shows the next time the clock moves on, which is
/// at the next load.
final class RenderMemo<Source: Equatable, Value> {
	private var context: RenderContext?
	private var entries: [String: (source: Source, value: Value)] = [:]

	/// The value made from `source` in `context`: the remembered one, or a
	/// new one from `make`.
	func value(for source: Source, id: String, in context: RenderContext, make: () -> Value) -> Value {
		if context != self.context {
			// Everything was made for another context. This also drops
			// what was kept for items that have left the list since.
			entries.removeAll(keepingCapacity: true)
			self.context = context
		}
		if let entry = entries[id], entry.source == source {
			return entry.value
		}
		let value = make()
		entries[id] = (source, value)
		return value
	}
}

/// What a rendered text depends on besides its item.
struct RenderContext: Equatable {
	var settings: TextSettings
	var now: Date
	/// For texts that come from a template; nil for the others.
	var templates: [TemplateKind: TemplateDefinition]?

	init(settings: TextSettings, now: Date, templates: PostTemplates? = nil) {
		self.settings = settings
		self.now = now
		self.templates = templates?.definitions
	}

	var environment: TextEnvironment {
		TextEnvironment(settings: settings, now: now)
	}
}
