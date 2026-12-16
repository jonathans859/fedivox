import Foundation
import Observation

/// How posts read, as the person set it: the text options and the
/// templates. Kept in UserDefaults as JSON, read once at launch; a stored
/// value that no longer decodes gives the defaults rather than nothing.
@MainActor
@Observable
public final class PostAppearance {
	public var text: TextSettings {
		didSet { save(text, Keys.text) }
	}

	public private(set) var templates: PostTemplates

	/// Whether VoiceOver reads posts in their own language.
	public var postLanguage: PostLanguageReading {
		didSet { defaults.set(postLanguage.rawValue, forKey: Keys.postLanguage) }
	}

	/// The text options for building labels: with the post's words marked
	/// when only they are read in the post's language.
	public var labelSettings: TextSettings {
		var settings = text
		settings.marksPostText = postLanguage == .text
		return settings
	}

	@ObservationIgnored private let defaults: UserDefaults

	enum Keys {
		static let text = "textSettings"
		static let templates = "postTemplates"
		static let postLanguage = "postLanguage"
	}

	public init(defaults: UserDefaults = .standard) {
		self.defaults = defaults
		text = Self.load(TextSettings.self, Keys.text, from: defaults) ?? .default
		let stored = Self.load([String: TemplateDefinition].self, Keys.templates, from: defaults) ?? [:]
		var definitions: [TemplateKind: TemplateDefinition] = [:]
		for (key, definition) in stored {
			if let kind = TemplateKind(rawValue: key) {
				definitions[kind] = definition
			}
		}
		templates = PostTemplates(definitions)
		postLanguage = PostLanguageReading(rawValue: defaults.string(forKey: Keys.postLanguage) ?? "") ?? .off
	}

	public func set(_ definition: TemplateDefinition, for kind: TemplateKind) {
		templates.set(definition, for: kind)
		saveTemplates()
	}

	public func resetToDefault(_ kind: TemplateKind) {
		templates.resetToDefault(kind)
		saveTemplates()
	}

	/// Only what differs from the defaults, so a later version's better
	/// defaults still reach everyone who never changed a template.
	private func saveTemplates() {
		var stored: [String: TemplateDefinition] = [:]
		for (kind, definition) in templates.definitions where definition != PostTemplates.default.definitions[kind] {
			stored[kind.rawValue] = definition
		}
		save(stored, Keys.templates)
	}

	private func save(_ value: some Encodable, _ key: String) {
		if let data = try? JSONEncoder().encode(value) {
			defaults.set(data, forKey: key)
		}
	}

	private static func load<T: Decodable>(_ type: T.Type, _ key: String, from defaults: UserDefaults) -> T? {
		guard let data = defaults.data(forKey: key) else { return nil }
		return try? JSONDecoder().decode(type, from: data)
	}
}
