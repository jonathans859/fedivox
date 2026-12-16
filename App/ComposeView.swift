import ClientModel
import MastodonAPI
import PhotosUI
import SwiftUI

/// Opens the writing screen, for a new post (nil) or a reply. Set by
/// `RootView`, which owns the sheet, so any screen can ask for it.
struct ComposeAction: Sendable {
	let open: @MainActor @Sendable (Status?) -> Void

	@MainActor func callAsFunction(replyingTo status: Status? = nil) {
		open(status)
	}
}

extension EnvironmentValues {
	@Entry var compose: ComposeAction? = nil
}

/// What the sheet is for.
struct ComposeRequest: Identifiable {
	let id = UUID()
	let replyTo: Status?
}

/// Writing a post or a reply: text, content warning, who sees it, language.
struct ComposeView: View {
	@State private var model: ComposeModel
	@FocusState private var textFocused: Bool
	@State private var confirmingDiscard = false
	@State private var pickingPictures = false
	@State private var pickedItems: [PhotosPickerItem] = []
	@State private var preparingPictures = false
	@Environment(\.dismiss) private var dismiss
	init(model: ComposeModel) {
		_model = State(initialValue: model)
	}

	var body: some View {
		NavigationStack {
			Form {
				if let replyTo = model.replyTo {
					Section {
						Text(PostText(html: replyTo.content, mentions: replyTo.mentions).text)
							.font(.subheadline)
							.lineLimit(4)
							.accessibilityLabel("Replying to: \(PostText(html: replyTo.content, mentions: replyTo.mentions).text)")
					}
				}
				Section {
					Toggle("Content warning", isOn: $model.hasContentWarning)
					if model.hasContentWarning {
						TextField("Warning", text: $model.contentWarning, axis: .vertical)
					}
					TextField(model.replyTo == nil ? "What's on your mind?" : "Your reply", text: $model.text, axis: .vertical)
						.lineLimit(5...)
						.focused($textFocused)
					Text(model.remainingDescription)
						.font(.footnote.weight(model.remaining < 0 ? .bold : .regular))
						.foregroundStyle(model.remaining < 0 ? Color.primary : Color.subtle)
				}
				ForEach(Array(model.attachments.enumerated()), id: \.element.id) { index, attachment in
					pictureSection(index: index, attachment: attachment)
				}
				Section {
					if preparingPictures {
						ProgressView("Adding pictures…")
					} else {
						Button(model.attachments.isEmpty ? "Add pictures" : "Add more pictures") {
							pickingPictures = true
						}
						.disabled(!model.canAddAttachment)
					}
				}
				Section {
					Picker("Visibility", selection: $model.visibility) {
						ForEach(ComposeModel.visibilities, id: \.0) { visibility, name in
							Text(name).tag(visibility)
						}
					}
					.pickerStyle(.menu)
					Picker("Language", selection: $model.language) {
						Text("Automatic").tag(String?.none)
						ForEach(languages, id: \.code) { language in
							Text(language.name).tag(String?.some(language.code))
						}
					}
					.pickerStyle(.menu)
				}
				if let progress = model.progress {
					Section {
						ProgressView(progress)
					}
				}
				if let reason = model.invalidReason {
					Section {
						Text(reason)
					}
				}
				if case .failed(let message) = model.phase {
					Section {
						Text(message)
					}
				}
			}
			.navigationTitle(model.title)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel", action: cancel)
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(model.replyTo == nil ? "Post" : "Reply", action: send)
						.disabled(!model.canSend)
				}
			}
			.confirmationDialog("Discard this post?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
				Button("Discard", role: .destructive) { dismiss() }
				Button("Keep writing", role: .cancel) {}
			}
			.interactiveDismissDisabled(hasWritten)
			.photosPicker(isPresented: $pickingPictures, selection: $pickedItems, maxSelectionCount: max(1, model.attachmentsLeft), matching: .images)
			.onChange(of: pickedItems) { _, items in
				guard !items.isEmpty else { return }
				pickedItems = []
				Task { await addPictures(items) }
			}
			.onChange(of: model.progress) { _, progress in
				// Uploading takes a moment after pressing Post.
				if let progress {
					AccessibilityNotification.Announcement(progress).post()
				}
			}
			.onChange(of: model.phase) { _, phase in
				// The result of pressing Post arrives later, with focus elsewhere.
				if case .failed(let message) = phase {
					AccessibilityNotification.Announcement(message).post()
				}
			}
			.task {
				// Set right away, the focus is dropped before the sheet is up.
				try? await Task.sleep(for: .milliseconds(500))
				textFocused = true
				await model.loadLimits()
			}
		}
	}

	/// A picture: its heading, its description, and buttons to move or
	/// remove it.
	private func pictureSection(index: Int, attachment: ComposeModel.Attachment) -> some View {
		let number = index + 1
		return Section {
			HStack(spacing: 12) {
				LocalPicture(data: attachment.file.data)
				Text("Picture \(number)")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
			}
			TextField("Description", text: description(of: attachment.id), axis: .vertical)
				.lineLimit(2...8)
			Button("Move picture \(number) up") { movePicture(attachment.id, by: -1) }
				.disabled(index == 0)
			Button("Move picture \(number) down") { movePicture(attachment.id, by: 1) }
				.disabled(index == model.attachments.count - 1)
			Button("Remove picture \(number)", role: .destructive) {
				model.removeAttachment(attachment.id)
				AccessibilityNotification.Announcement("Picture \(number) removed.").post()
			}
			.foregroundStyle(Color.destructive)
		}
	}

	/// The picture's description, found by id so a moved or removed one
	/// never writes to another.
	private func description(of id: Int) -> Binding<String> {
		Binding(
			get: { model.attachments.first { $0.id == id }?.description ?? "" },
			set: { value in
				if let index = model.attachments.firstIndex(where: { $0.id == id }) {
					model.attachments[index].description = value
				}
			}
		)
	}

	private func movePicture(_ id: Int, by offset: Int) {
		if let position = model.moveAttachment(id, by: offset) {
			AccessibilityNotification.Announcement("Moved to picture \(position).").post()
		}
	}

	private func addPictures(_ items: [PhotosPickerItem]) async {
		preparingPictures = true
		let files = await PictureFile.load(items, maxPixels: PictureFile.postPixels, name: "picture")
		preparingPictures = false
		for file in files {
			model.attach(file)
		}
		let added = files.count == 1 ? "Picture added." : "\(files.count) pictures added."
		let message = files.count == items.count ? added : "\(added) \(items.count - files.count) couldn't be read."
		AccessibilityNotification.Announcement(files.isEmpty ? "The pictures couldn't be read." : message).post()
	}

	/// More than the mentions a reply starts with, or a picture.
	private var hasWritten: Bool {
		let started = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
		let mentionsOnly = started.split(separator: " ").allSatisfy { $0.hasPrefix("@") }
		return (!started.isEmpty && !mentionsOnly) || !model.attachments.isEmpty
	}

	private func cancel() {
		if hasWritten {
			confirmingDiscard = true
		} else {
			dismiss()
		}
	}

	private func send() {
		Task {
			guard await model.send() != nil else { return }
			let done = model.replyTo == nil ? "Posted." : "Reply sent."
			Haptics.confirmed()
			dismiss()
			try? await Task.sleep(for: .milliseconds(600))
			AccessibilityNotification.Announcement(done).post()
		}
	}

	/// Every language with a two-letter code, by name, plus the replied
	/// post's own if it has none.
	private var languages: [(code: String, name: String)] {
		var codes = Locale.LanguageCode.isoLanguageCodes.map(\.identifier).filter { $0.count == 2 }
		if let current = model.language, !codes.contains(current) {
			codes.append(current)
		}
		return codes
			.map { (code: $0, name: Locale.current.localizedString(forLanguageCode: $0) ?? $0) }
			.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
	}
}
