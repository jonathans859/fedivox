import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

private func me() throws -> Account {
	var account = try MastodonJSON.decoder().decode(Account.self, from: TestFixtures.data("live-verify-credentials"))
	account.displayName = "Alice"
	account.locked = true
	account.bot = false
	account.discoverable = true
	account.source = Account.Source(note: "Hello there.", fields: [Account.Field(name: "Pronouns", value: "she/her", verifiedAt: nil)])
	return account
}

private final class Saved: @unchecked Sendable {
	private let lock = NSLock()
	private(set) var updates: [ProfileUpdate] = []
	func add(_ update: ProfileUpdate) { lock.withLock { updates.append(update) } }
}

@MainActor
@Suite struct ProfileEditorTests {
	private func editor(limit: Int? = nil, saved: Saved = Saved(), failing: Bool = false) throws -> ProfileEditor {
		let account = try me()
		return ProfileEditor(services: ProfileEditor.Services(
			credentials: { account },
			maxFields: { limit },
			save: { update in
				if failing { throw MastodonError.unprocessable(serverMessage: "Display name is too long") }
				saved.add(update)
				return account
			}
		))
	}

	@Test func readsTheProfileAsTyped() async throws {
		let editor = try editor()
		await editor.load()
		#expect(editor.phase == .editing)
		#expect(editor.displayName == "Alice")
		#expect(editor.note == "Hello there.")
		#expect(editor.fields.map(\.name) == ["Pronouns"])
		#expect(editor.locked)
		#expect(editor.discoverable)
		#expect(editor.maxFields == 4)
		#expect(!editor.hasChanges)
		#expect(!editor.canSave)
	}

	@Test func theServerSaysHowManyFields() async throws {
		let editor = try editor(limit: 10)
		await editor.load()
		#expect(editor.maxFields == 10)
	}

	@Test func savesWhatChanged() async throws {
		let saved = Saved()
		let editor = try editor(saved: saved)
		await editor.load()
		editor.note = "  New bio.  "
		editor.addField()
		editor.fields[1].name = "Website"
		editor.fields[1].value = "alice.example"
		editor.addField() // left empty: not sent
		#expect(editor.canSave)
		#expect(await editor.save() != nil)
		let update = try #require(saved.updates.first)
		#expect(update.note == "New bio.")
		#expect(update.fields.map(\.name) == ["Pronouns", "Website"])
		#expect(!editor.hasChanges)
	}

	@Test func aFieldWithContentNeedsALabel() async throws {
		let editor = try editor()
		await editor.load()
		editor.addField()
		editor.fields[1].value = "something"
		#expect(editor.invalidReason == "Field 2 needs a label.")
		#expect(!editor.canSave)
	}

	@Test func fieldsMoveAndStopAtTheEdges() async throws {
		let editor = try editor()
		await editor.load()
		editor.addField()
		let second = editor.fields[1].id
		#expect(editor.moveField(second, by: -1) == 1)
		#expect(editor.fields.first?.id == second)
		#expect(editor.moveField(second, by: -1) == nil)
		editor.removeField(second)
		#expect(editor.fields.map(\.name) == ["Pronouns"])
	}

	@Test func noMoreFieldsThanTheServerTakes() async throws {
		let editor = try editor(limit: 2)
		await editor.load()
		editor.addField()
		#expect(!editor.canAddField)
		editor.addField()
		#expect(editor.fields.count == 2)
	}

	@Test func aRefusalSaysWhy() async throws {
		let editor = try editor(failing: true)
		await editor.load()
		editor.displayName = "A very long name"
		#expect(await editor.save() == nil)
		#expect(editor.problem == "Display name is too long.")
		#expect(editor.hasChanges)
	}
}

@MainActor
@Suite struct ProfilePictureTests {
	@Test func aNewPictureAndItsDescriptionAreSent() async throws {
		var account = try MastodonJSON.decoder().decode(Account.self, from: TestFixtures.data("live-verify-credentials"))
		account.avatarDescription = "Old"
		let me = account
		let saved = Saved()
		let editor = ProfileEditor(services: ProfileEditor.Services(
			credentials: { me },
			maxFields: { nil },
			save: { saved.add($0); return me }
		))
		await editor.load()
		#expect(editor.avatarDescription == "Old")
		#expect(!editor.hasChanges)
		editor.avatar = FileUpload(data: Data([1, 2, 3]), filename: "avatar.jpg", mimeType: "image/jpeg")
		editor.avatarDescription = "A cat. "
		#expect(editor.hasChanges)
		_ = await editor.save()
		let update = try #require(saved.updates.first)
		#expect(update.avatar?.filename == "avatar.jpg")
		#expect(update.header == nil)
		#expect(update.avatarDescription == "A cat.")
		#expect(editor.avatar == nil)
		#expect(!editor.hasChanges)
	}
}
