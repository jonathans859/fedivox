import Foundation
import Observation

/// Editing one kind's template: as parts in a list, or written in the
/// template language. Every change is saved at once, like any setting.
@MainActor
@Observable
public final class TemplateBuilder {
	public enum Mode: Equatable, Sendable {
		case parts
		case written
	}

	public let kind: TemplateKind
	public private(set) var parts: [TemplatePart]
	/// The written template; the parts turned into syntax until edited.
	public var source: String {
		didSet {
			if mode == .written, source != oldValue {
				appearance.set(.written(source), for: kind)
			}
		}
	}
	public private(set) var mode: Mode
	public var sample: TemplateSample

	private let appearance: PostAppearance

	public init(kind: TemplateKind, appearance: PostAppearance) {
		self.kind = kind
		self.appearance = appearance
		sample = TemplateSample.samples(for: kind)[0]
		switch appearance.templates.definitions[kind] {
		case .written(let text)?:
			parts = PostTemplates.defaultLayouts[kind]?.parts ?? []
			source = text
			mode = .written
		case .layout(let layout)?:
			parts = layout.parts
			source = layout.source
			mode = .parts
		case nil:
			let defaults = PostTemplates.defaultLayouts[kind]?.parts ?? []
			parts = defaults
			source = TemplateLayout(defaults).source
			mode = .parts
		}
	}

	/// "Post", "Boost", "Notification".
	public var title: String { kind.name }

	/// The fields this kind can show, with what each holds.
	public var catalog: [TemplateVariable] {
		kind == .notification ? PostVariables.notificationCatalog + PostVariables.catalog : PostVariables.catalog
	}

	/// What it reads like with the chosen sample. A template that gives
	/// nothing reads "author: text" instead, as posts would.
	public var preview: String {
		appearance.templates.render(kind, sample.values)
	}

	/// The mistake in the written template, as "Line 2: …".
	public var problem: String? {
		mode == .written ? appearance.templates.error(for: kind)?.message : nil
	}

	public var samples: [TemplateSample] { TemplateSample.samples(for: kind) }

	// MARK: Parts

	/// "Author", "Comma", "Text: says", "Content warning, with Content
	/// warning: before".
	public func label(for part: TemplatePart) -> String {
		switch part.kind {
		case .separator(let separator):
			return separator.name
		case .text(let text):
			return "Text: \(text)"
		case .field(let name, let before, let after):
			let field = Self.fieldName(name)
			let before = before.trimmingCharacters(in: .whitespaces)
			let after = after.trimmingCharacters(in: .whitespaces)
			switch (before.isEmpty, after.isEmpty) {
			case (true, true): return field
			case (false, true): return "\(field), with \(before) before"
			case (true, false): return "\(field), with \(after) after"
			case (false, false): return "\(field), with \(before) before and \(after) after"
			}
		}
	}

	/// "content_warning" reads "Content warning".
	public static func fieldName(_ name: String) -> String {
		let words = name.replacingOccurrences(of: "_", with: " ")
		return words.prefix(1).uppercased() + words.dropFirst()
	}

	public func add(_ part: TemplatePart) {
		parts.append(part)
		saveParts()
	}

	public func replace(_ part: TemplatePart) {
		guard let index = parts.firstIndex(where: { $0.id == part.id }) else { return }
		parts[index] = part
		saveParts()
	}

	public func remove(_ id: UUID) {
		parts.removeAll { $0.id == id }
		saveParts()
	}

	/// Moves a part up (negative) or down; answers its new position, from 1,
	/// or nil when it can't go further.
	@discardableResult
	public func move(_ id: UUID, by offset: Int) -> Int? {
		guard let index = parts.firstIndex(where: { $0.id == id }) else { return nil }
		let target = index + offset
		guard parts.indices.contains(target) else { return nil }
		parts.swapAt(index, target)
		saveParts()
		return target + 1
	}

	/// For drag and drop in edit mode.
	public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
		let moving = source.sorted().map { parts[$0] }
		var rest = parts.enumerated().filter { !source.contains($0.offset) }.map(\.element)
		let before = source.filter { $0 < destination }.count
		rest.insert(contentsOf: moving, at: min(destination - before, rest.count))
		parts = rest
		saveParts()
	}

	// MARK: Modes

	/// Writes the parts as syntax, to edit by hand from there.
	public func writeByHand() {
		source = TemplateLayout(parts).source
		mode = .written
		appearance.set(.written(source), for: kind)
	}

	/// Back to the parts list, as they were before writing.
	public func useParts() {
		mode = .parts
		saveParts()
	}

	public func resetToDefault() {
		// Parts mode first: changing the source in written mode saves it.
		mode = .parts
		parts = PostTemplates.defaultLayouts[kind]?.parts ?? []
		source = TemplateLayout(parts).source
		appearance.resetToDefault(kind)
	}

	private func saveParts() {
		guard mode == .parts else { return }
		appearance.set(.layout(TemplateLayout(parts)), for: kind)
	}
}

extension TemplateKind {
	public var name: String {
		switch self {
		case .post: "Post"
		case .boost: "Boost"
		case .notification: "Notification"
		}
	}
}

/// Made-up values to preview a template with.
public struct TemplateSample: Sendable, Hashable, Identifiable {
	public let id: String
	public let name: String
	public let values: [String: TemplateValue]

	public static func samples(for kind: TemplateKind) -> [TemplateSample] {
		switch kind {
		case .post: [plain, warned, reply]
		case .boost: [boost]
		case .notification: [favourite, mention, follow]
		}
	}

	private static let post: [String: TemplateValue] = [
		"author": "Alice",
		"handle": "alice@example.social",
		"text": "The first snow fell on the harbour this morning.",
		"time": "4 minutes ago",
		"relative_time": "4 minutes ago",
		"absolute_time": "Dec 16, 2026 at 9:41 AM",
		"replies": "2 replies",
		"favourites": "5 favourites",
		"media": "Image: Boats in the snow.",
		"media_count": "1 attachment",
		"language": "en",
	]

	static let plain = TemplateSample(id: "plain", name: "A plain post", values: post)

	static let warned = TemplateSample(id: "warned", name: "A post with a content warning", values: post.merging([
		"content_warning": "Food",
		"text": "",
		"text_hidden": true,
		"media": "",
		"media_count": "",
	]) { $1 })

	static let reply = TemplateSample(id: "reply", name: "A reply, edited", values: post.merging([
		"reply_to": "Bob",
		"is_reply": true,
		"edited": true,
		"visibility": "followers only",
		"text": "@bob Same here, it's lovely.",
		"media": "",
		"media_count": "",
	]) { $1 })

	static let boost = TemplateSample(id: "boost", name: "A boost", values: post.merging([
		"booster": "Carol",
		"boosts": "12 boosts",
	]) { $1 })

	private static let notification: [String: TemplateValue] = [
		"actor": "Dave",
		"actor_handle": "dave@example.social",
		"time": "1 minute ago",
		"relative_time": "1 minute ago",
		"absolute_time": "Dec 16, 2026 at 9:44 AM",
	]

	static let favourite = TemplateSample(id: "favourite", name: "A favourite", values: notification.merging(post.filter { ["text", "author", "handle"].contains($0.key) }) { a, _ in a }.merging([
		"action": "favourited your post",
	]) { $1 })

	static let mention = TemplateSample(id: "mention", name: "A mention", values: notification.merging([
		"action": "mentioned you",
		"author": "Dave",
		"text": "@alice Are you coming to the harbour later?",
	]) { $1 })

	static let follow = TemplateSample(id: "follow", name: "A follow", values: notification.merging([
		"action": "followed you",
	]) { $1 })
}
