import Foundation
import MastodonAPI

/// The kinds of item that have their own template.
public enum TemplateKind: String, Sendable, Hashable, Codable, CaseIterable {
	case post
	case boost
	case notification
}

/// The templates that turn posts and notifications into what VoiceOver reads,
/// parsed once. A template with a mistake falls back to the plain
/// "author: text" until it's fixed, so a typo never leaves posts silent.
public struct PostTemplates: Sendable {
	/// Most important first: who, then what they wrote, then the extras, then
	/// when. Each line is left out when it's empty.
	public static let defaultSources: [TemplateKind: String] = [
		.post: """
			{{ author }}{% if reply_to %}, replying to {{ reply_to }}{% endif %}
			{% if content_warning %}Content warning: {{ content_warning }}{% endif %}
			{{ text }}
			{% if quote_text %}Quoting {{ quote_author }}: {{ quote_text }}{% endif %}{{ quote_status }}
			{{ media }}
			{{ poll }}
			{{ card }}
			{{ time }}{% if visibility %}, {{ visibility }}{% endif %}{% if edited %}, edited{% endif %}
			""",
		.boost: """
			{{ booster }} boosted {{ author }}
			{% if content_warning %}Content warning: {{ content_warning }}{% endif %}
			{{ text }}
			{% if quote_text %}Quoting {{ quote_author }}: {{ quote_text }}{% endif %}{{ quote_status }}
			{{ media }}
			{{ poll }}
			{{ card }}
			{{ time }}
			""",
		.notification: """
			{{ actor }} {{ action }}
			{% if content_warning %}Content warning: {{ content_warning }}{% endif %}
			{{ text }}
			{{ media }}
			{{ poll }}
			{{ time }}
			""",
	]

	public private(set) var sources: [TemplateKind: String]
	private var parsed: [TemplateKind: Result<Template, TemplateError>]

	/// Kinds missing from `sources` use the defaults.
	public init(sources: [TemplateKind: String] = [:]) {
		self.sources = Self.defaultSources.merging(sources) { _, custom in custom }
		self.parsed = self.sources.mapValues(Self.parse)
	}

	public static let `default` = PostTemplates()

	public mutating func setSource(_ source: String, for kind: TemplateKind) {
		sources[kind] = source
		parsed[kind] = Self.parse(source)
	}

	public mutating func resetToDefault(_ kind: TemplateKind) {
		setSource(Self.defaultSources[kind] ?? "", for: kind)
	}

	/// The mistake in a kind's template, if it has one.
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

	func render(_ kind: TemplateKind, _ values: [String: TemplateValue]) -> String {
		if case .success(let template)? = parsed[kind] {
			return template.render(values)
		}
		return Self.fallback(kind, values)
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
