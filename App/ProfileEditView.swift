import ClientModel
import MastodonAPI
import SwiftUI

/// Editing your own profile: name, bio, fields and who can follow and find
/// you. Each section starts with its heading as a row, so the headings
/// rotor reaches it.
struct ProfileEditView: View {
	@State private var editor: ProfileEditor
	/// Gets the account as saved.
	let onSaved: (Account) -> Void
	@Environment(\.dismiss) private var dismiss

	init(editor: ProfileEditor, onSaved: @escaping (Account) -> Void) {
		_editor = State(initialValue: editor)
		self.onSaved = onSaved
	}

	var body: some View {
		NavigationStack {
			content
				.navigationTitle("Edit profile")
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .cancellationAction) {
						Button("Cancel") { dismiss() }
					}
					ToolbarItem(placement: .confirmationAction) {
						Button("Save") {
							Task { await save() }
						}
						.disabled(!editor.canSave)
					}
				}
		}
		.interactiveDismissDisabled(editor.hasChanges)
		.task { await editor.load() }
	}

	@ViewBuilder
	private var content: some View {
		switch editor.phase {
		case .loading:
			ProgressView("Loading your profile…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load your profile", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await editor.load() }
				}
			}
		case .editing:
			form
		}
	}

	private var form: some View {
		Form {
			if let problem = editor.problem ?? editor.invalidReason {
				Section {
					Label(problem, systemImage: "exclamationmark.triangle")
				}
			}
			Section {
				heading("Name and bio")
				TextField("Display name", text: $editor.displayName)
					.textContentType(.name)
				TextField("Bio", text: $editor.note, axis: .vertical)
					.lineLimit(3...12)
			}
			ForEach(Array(editor.fields.enumerated()), id: \.element.id) { index, field in
				fieldSection(index: index, id: field.id)
			}
			Section {
				Button("Add field") {
					editor.addField()
				}
				.disabled(!editor.canAddField)
			}
			Section {
				heading("Followers and discovery")
				Toggle("Approve new followers", isOn: $editor.locked)
				Toggle("Suggest my account to others", isOn: $editor.discoverable)
				Toggle("Bot account", isOn: $editor.bot)
			}
			if editor.isSaving {
				Section {
					ProgressView("Saving…")
				}
			}
		}
	}

	/// A field: its label and content, with buttons to move and remove it.
	private func fieldSection(index: Int, id: Int) -> some View {
		let number = index + 1
		return Section {
			heading("Field \(number)")
			TextField("Label", text: binding(id, \.name))
			TextField("Content", text: binding(id, \.value))
			Button("Move field \(number) up") { move(id, by: -1) }
				.disabled(index == 0)
			Button("Move field \(number) down") { move(id, by: 1) }
				.disabled(index == editor.fields.count - 1)
			Button("Remove field \(number)", role: .destructive) {
				editor.removeField(id)
				AccessibilityNotification.Announcement("Field \(number) removed.").post()
			}
		}
	}

	private func heading(_ text: String) -> some View {
		Text(text)
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
	}

	/// The field's text, found by id so a moved or removed field never
	/// writes to another.
	private func binding(_ id: Int, _ key: WritableKeyPath<ProfileEditor.EditableField, String>) -> Binding<String> {
		Binding(
			get: { editor.fields.first { $0.id == id }?[keyPath: key] ?? "" },
			set: { value in
				if let index = editor.fields.firstIndex(where: { $0.id == id }) {
					editor.fields[index][keyPath: key] = value
				}
			}
		)
	}

	private func move(_ id: Int, by offset: Int) {
		if let position = editor.moveField(id, by: offset) {
			AccessibilityNotification.Announcement("Moved to field \(position).").post()
		}
	}

	private func save() async {
		if let saved = await editor.save() {
			Haptics.confirmed()
			onSaved(saved)
			dismiss()
		} else if let problem = editor.problem {
			AccessibilityNotification.Announcement(problem).post()
		}
	}
}
