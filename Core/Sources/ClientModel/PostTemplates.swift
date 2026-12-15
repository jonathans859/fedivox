import Foundation
import MastodonAPI

/// The kinds of item that have their own template.
public enum TemplateKind: String, Sendable, Hashable, Codable, CaseIterable {
	case post
	case boost
	case notification
}

/// How one kind is turned into text: built from parts in the template
/// builder, or written by hand in the template language for full control.
public enum TemplateDefinition: Sendable, Hashable, Codable {
	case layout(TemplateLayout)
	case written(String)
}

/// The templates that turn posts and notifications into what VoiceOver reads.
/// A written template with a mistake falls back to the plain "author: text"
/// until it's fixed, so a typo never leaves posts silent.
public struct PostTemplates: Sendable {
	/// Most important first: who, then what they wrote, then the extras, then
	/// when. Empty parts leave nothing behind.
	public static let defaultLayouts: [TemplateKind: TemplateLayout] = [
		.post: TemplateLayout([.field("author"), .separator(.comma), suggested("reply_to")] + body + [.separator(.newLine)] + postFooter),
		.boost: TemplateLayout([suggested("booster"), .field("author")] + body + [.separator(.newLine), .field("time")]),
		.notification: TemplateLayout([.field("actor"), .field("action")] + notificationBody + [.separator(.newLine), .field("time")]),
	]

	private static let body: [TemplatePart] = [
		.separator(.newLine), suggested("content_warning"),
		.separator(.newLine), .field("text"),
		.separator(.newLine), suggested("quote_author"), .field("quote_text"), .field("quote_status"),
		.separator(.newLine), .field("media"),
		.separator(.newLine), .field("poll"),
		.separator(.newLine), .field("card"),
	]

	private static let notificationBody: [TemplatePart] = [
		.separator(.newLine), suggested("content_warning"),
		.separator(.newLine), .field("text"),
		.separator(.newLine), .field("media"),
		.separator(.newLine), .field("poll"),
	]

	private static let postFooter: [TemplatePart] = [
		.field("time"), .separator(.comma), .field("visibility"), .separator(.comma), suggested("edited"),
	]

	/// A field with the catalog's suggested text, as the builder adds it.
	private static func suggested(_ name: String) -> TemplatePart {
		let all = PostVariables.catalog + PostVariables.notificationCatalog
		return all.first { $0.name == name }?.part ?? .field(name)
	}

	public private(set) var definitions: [TemplateKind: TemplateDefinition]
	private var parsed: [TemplateKind: Result<Template, TemplateError>] = [:]

	/// Kinds missing from `definitions` use the default layouts.
	public init(_ definitions: [TemplateKind: TemplateDefinition] = [:]) {
		self.definitions = Self.defaultLayouts.mapValues(TemplateDefinition.layout)
		for (kind, definition) in definitions {
			set(definition, for: kind)
		}
	}

	public static let `default` = PostTemplates()

	public mutating func set(_ definition: TemplateDefinition, for kind: TemplateKind) {
		definitions[kind] = definition
		if case .written(let source) = definition {
			parsed[kind] = Self.parse(source)
		} else {
			parsed[kind] = nil
		}
	}

	public mutating func resetToDefault(_ kind: TemplateKind) {
		set(.layout(Self.defaultLayouts[kind] ?? TemplateLayout([])), for: kind)
	}

	/// The mistake in a written template, if it has one.
	public func error(for kind: TemplateKind) -> TemplateError? {
		if case .failure(let error)? = parsed[kind] { return error }
		return nil
	}

	/// What VoiceOver reads for a post or a boost.
	public func label(for status: Status, in environment: TextEnvironment) -> String {
		let kind: TemplateKind = status.reblog == nil ? .post : .boost
		return render(kind, PostVariables.values(for: status, in: environment))
	}

	/// What VoiceOver reads for a notification.
	public func label(for notification: MastodonNotification, in environment: TextEnvironment) -> String {
		render(.notification, PostVariables.values(for: notification, in: environment))
	}

	/// Also what the builder's live preview shows, for the sample values.
	public func render(_ kind: TemplateKind, _ values: [String: TemplateValue]) -> String {
		let text: String
		switch definitions[kind] {
		case .layout(let layout)?:
			text = layout.render(values)
		case .written?:
			if case .success(let template)? = parsed[kind] {
				text = template.render(values)
			} else {
				text = ""
			}
		case nil:
			text = ""
		}
		// A layout with every part removed, or a template that renders
		// nothing, would leave the item silent.
		return text.isEmpty ? Self.fallback(kind, values) : text
	}

	/// "Alice: text", or "Bob followed you", without any template.
	static func fallback(_ kind: TemplateKind, _ values: [String: TemplateValue]) -> String {
		func string(_ name: String) -> String {
			if case .text(let value)? = values[name] { return value }
			return ""
		}
		let who = kind == .notification ? "\(string("actor")) \(string("action"))" : string("author")
		let warning = string("content_warning")
		let what = warning.isEmpty ? string("text") : "Content warning: \(warning)"
		return what.isEmpty ? who : "\(who): \(what)"
	}

	private static func parse(_ source: String) -> Result<Template, TemplateError> {
		do {
			return .success(try Template(source))
		} catch {
			return .failure(error)
		}
	}
}
