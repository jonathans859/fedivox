import ClientModel
import MastodonAPI
import PhotosUI
import SwiftUI

/// Editing your own profile: name, bio, fields and who can follow and find
/// you. Each section starts with its heading as a row, so the headings
/// rotor reaches it.
struct ProfileEditView: View {
	@State private var editor: ProfileEditor
	/// Gets the account as saved.
	let onSaved: (Account) -> Void
	@Environment(\.dismiss) private var dismiss
	@Environment(\.feedback) private var feedback
	@State private var choosingPicture = false
	/// Which picture the photo picker is choosing; kept after it closes.
	@State private var target: Picture = .avatar
	@State private var pickedItem: PhotosPickerItem?

	/// Which picture is being chosen.
	private enum Picture {
		case avatar, header
	}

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
		.photosPicker(isPresented: $choosingPicture, selection: $pickedItem, matching: .images)
		.onChange(of: pickedItem) { _, item in
			guard let item else { return }
			pickedItem = nil
			let picture = target
			Task { await use(item, for: picture) }
		}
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
				heading("Profile picture")
				pictureRow(new: editor.avatar, current: editor.currentAvatar, choose: "Choose a profile picture", target: .avatar)
				TextField("Description", text: $editor.avatarDescription, axis: .vertical)
					.lineLimit(1...4)
			}
			Section {
				heading("Header image")
				pictureRow(new: editor.header, current: editor.currentHeader, choose: "Choose a header image", target: .header)
				TextField("Description", text: $editor.headerDescription, axis: .vertical)
					.lineLimit(1...4)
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
			.foregroundStyle(Color.destructive)
		}
	}

	/// The picture (the new one once chosen) and a button to choose another.
	private func pictureRow(new: FileUpload?, current: URL?, choose: String, target: Picture) -> some View {
		HStack(spacing: 12) {
			if let new {
				LocalPicture(data: new.data)
			} else if let current {
				AsyncImage(url: current) { phase in
					if let image = phase.image {
						image.resizable().scaledToFill()
					} else {
						Color.secondary.opacity(0.2)
					}
				}
				.frame(width: 64, height: 64)
				.clipShape(RoundedRectangle(cornerRadius: 8))
				.accessibilityHidden(true)
			}
			Button(choose) {
				self.target = target
				choosingPicture = true
			}
		}
	}

	private func use(_ item: PhotosPickerItem, for target: Picture) async {
		let pixels = target == .avatar ? PictureFile.avatarPixels : PictureFile.headerPixels
		let name = target == .avatar ? "avatar" : "header"
		guard let file = await PictureFile.load([item], maxPixels: pixels, name: name).first else {
			AccessibilityNotification.Announcement("The picture couldn't be read.").post()
			return
		}
		switch target {
		case .avatar: editor.avatar = file
		case .header: editor.header = file
		}
		AccessibilityNotification.Announcement(target == .avatar ? "New profile picture chosen. It's saved with the profile." : "New header image chosen. It's saved with the profile.").post()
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
			feedback?.done()
			onSaved(saved)
			dismiss()
		} else if let problem = editor.problem {
			feedback?.failed()
			AccessibilityNotification.Announcement(problem).post()
		}
	}
}
