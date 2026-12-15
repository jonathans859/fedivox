import Foundation
import MastodonAPI
import Observation

/// Editing the signed-in account's profile: name, bio, fields and a few
/// switches, as typed. Pictures aren't edited here yet.
@MainActor
@Observable
public final class ProfileEditor {
	public enum Phase: Equatable, Sendable {
		case loading
		case editing
		/// The message is a sentence.
		case failed(String)
	}

	public struct EditableField: Identifiable, Hashable, Sendable {
		public let id: Int
		public var name: String
		public var value: String
	}

	public private(set) var phase: Phase = .loading
	public var displayName = ""
	public var note = ""
	public var fields: [EditableField] = []
	public var locked = false
	public var bot = false
	public var discoverable = false
	/// A new profile picture chosen here, sent with the rest.
	public var avatar: FileUpload?
	/// A new header image chosen here.
	public var header: FileUpload?
	public var avatarDescription = ""
	public var headerDescription = ""
	/// The pictures as they are now, to show until new ones are chosen.
	public private(set) var currentAvatar: URL?
	public private(set) var currentHeader: URL?
	/// How many fields the server takes.
	public private(set) var maxFields = 4
	public private(set) var isSaving = false
	/// Why saving failed, as a sentence.
	public private(set) var problem: String?

	private var original: ProfileUpdate?
	private var nextFieldID = 0
	private let services: Services

	/// How the editor reaches the server, so tests can stand in for it.
	public struct Services: Sendable {
		/// The signed-in account, with what it was typed as.
		public var credentials: @Sendable () async throws -> Account
		/// How many fields the server takes, if it says.
		public var maxFields: @Sendable () async -> Int?
		public var save: @Sendable (ProfileUpdate) async throws -> Account

		public init(
			credentials: @escaping @Sendable () async throws -> Account,
			maxFields: @escaping @Sendable () async -> Int?,
			save: @escaping @Sendable (ProfileUpdate) async throws -> Account
		) {
			self.credentials = credentials
			self.maxFields = maxFields
			self.save = save
		}

		public static func live(_ client: MastodonClient) -> Services {
			Services(
				credentials: { try await client.verifyCredentials() },
				maxFields: { try? await client.instanceInfo().configuration?.accounts?.maxProfileFields },
				save: { try await client.updateProfile($0) }
			)
		}
	}

	public init(services: Services) {
		self.services = services
	}

	public convenience init(client: MastodonClient) {
		self.init(services: .live(client))
	}

	/// Reads the profile as it was typed.
	public func load() async {
		phase = .loading
		async let limit = services.maxFields()
		do {
			let account = try await services.credentials()
			fill(from: account)
			if let limit = await limit, limit > 0 {
				maxFields = max(limit, fields.count)
			} else {
				maxFields = max(4, fields.count)
			}
			phase = .editing
		} catch {
			phase = .failed(TimelineModel.message(for: error, loading: "your profile"))
		}
	}

	private func fill(from account: Account) {
		displayName = account.displayName
		note = account.source?.note ?? PostText(html: account.note).text
		let typed = account.source?.fields ?? account.fields.map {
			Account.Field(name: $0.name, value: PostText(html: $0.value).text, verifiedAt: nil)
		}
		fields = typed.map { field in
			defer { nextFieldID += 1 }
			return EditableField(id: nextFieldID, name: field.name, value: field.value)
		}
		locked = account.locked
		bot = account.bot
		discoverable = account.discoverable ?? false
		avatar = nil
		header = nil
		avatarDescription = account.avatarDescription ?? ""
		headerDescription = account.headerDescription ?? ""
		currentAvatar = account.pictureURL
		currentHeader = account.headerURL
		original = update
	}

	/// What would be saved: texts trimmed, empty fields left out.
	public var update: ProfileUpdate {
		ProfileUpdate(
			displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
			note: note.trimmingCharacters(in: .whitespacesAndNewlines),
			fields: fields.compactMap { field in
				let name = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
				let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
				if name.isEmpty && value.isEmpty { return nil }
				return ProfileUpdate.Field(name: name, value: value)
			},
			locked: locked,
			bot: bot,
			discoverable: discoverable,
			avatar: avatar,
			header: header,
			avatarDescription: avatarDescription.trimmingCharacters(in: .whitespacesAndNewlines),
			headerDescription: headerDescription.trimmingCharacters(in: .whitespacesAndNewlines)
		)
	}

	public var hasChanges: Bool {
		phase == .editing && update != original
	}

	/// Why it can't be saved as it is, as a sentence: a field with content
	/// needs a label, or the server drops it.
	public var invalidReason: String? {
		for (index, field) in fields.enumerated() {
			let name = field.name.trimmingCharacters(in: .whitespacesAndNewlines)
			let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
			if name.isEmpty && !value.isEmpty {
				return "Field \(index + 1) needs a label."
			}
		}
		return nil
	}

	public var canSave: Bool {
		hasChanges && invalidReason == nil && !isSaving
	}

	public var canAddField: Bool {
		fields.count < maxFields
	}

	public func addField() {
		guard canAddField else { return }
		fields.append(EditableField(id: nextFieldID, name: "", value: ""))
		nextFieldID += 1
	}

	public func removeField(_ id: Int) {
		fields.removeAll { $0.id == id }
	}

	/// Moves a field up (-1) or down (+1). Answers its new position,
	/// counted from 1, or nil when it can't move that way.
	@discardableResult
	public func moveField(_ id: Int, by offset: Int) -> Int? {
		guard let index = fields.firstIndex(where: { $0.id == id }) else { return nil }
		let target = index + offset
		guard fields.indices.contains(target) else { return nil }
		fields.swapAt(index, target)
		return target + 1
	}

	/// Saves the profile. Answers the account as the server has it now, or
	/// nil with `problem` set.
	public func save() async -> Account? {
		guard canSave else { return nil }
		isSaving = true
		problem = nil
		defer { isSaving = false }
		do {
			let saved = try await services.save(update)
			// The pictures are the server's now.
			avatar = nil
			header = nil
			currentAvatar = saved.pictureURL
			currentHeader = saved.headerURL
			original = update
			return saved
		} catch {
			if let error = error as? MastodonError {
				problem = error.message
			} else {
				problem = "Couldn't save your profile. Try again."
			}
			return nil
		}
	}
}
