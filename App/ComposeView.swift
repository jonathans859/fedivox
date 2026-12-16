import ClientModel
import MastodonAPI
import PhotosUI
import SwiftUI

/// Opens the writing screen, for a new post, a reply or a quote. Set by
/// `RootView`, which owns the sheet, so any screen can ask for it.
struct ComposeAction: Sendable {
	let open: @MainActor @Sendable (ComposeRequest) -> Void

	@MainActor func callAsFunction(replyingTo status: Status? = nil) {
		open(ComposeRequest(replyTo: status, quoting: nil))
	}

	@MainActor func callAsFunction(quoting status: Status) {
		open(ComposeRequest(replyTo: nil, quoting: status))
	}
}

extension EnvironmentValues {
	@Entry var compose: ComposeAction? = nil
}

/// What the sheet is for.
struct ComposeRequest: Identifiable, Sendable {
	let id = UUID()
	let replyTo: Status?
	let quoting: Status?
}

/// Writing a post or a reply: text, content warning, who sees it, language.
struct ComposeView: View {
	@State private var model: ComposeModel
	@FocusState private var textFocused: Bool
	/// The cursor in the text, for @mention and #hashtag suggestions.
	@State private var selection: TextSelection?
	@State private var confirmingDiscard = false
	@State private var pickingPictures = false
	@State private var pickedItems: [PhotosPickerItem] = []
	@State private var preparingPictures = false
	@Environment(\.dismiss) private var dismiss
	@Environment(\.feedback) private var feedback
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
				if let quoting = model.quoting {
					Section {
						Text(PostText(html: quoting.content, mentions: quoting.mentions).text)
							.font(.subheadline)
							.lineLimit(4)
							.accessibilityLabel("Quoting: \(PostText(html: quoting.content, mentions: quoting.mentions).text)")
						if let note = model.quoteNote {
							Text(note)
								.font(.subheadline)
						}
					}
				}
				Section {
					Toggle("Content warning", isOn: $model.hasContentWarning)
					if model.hasContentWarning {
						TextField("Warning", text: $model.contentWarning, axis: .vertical)
					}
					TextField(text: $model.text, selection: $selection, prompt: Text(placeholder), axis: .vertical) {
						Text(placeholder)
					}
						.lineLimit(5...)
						.focused($textFocused)
					if !model.suggestions.isEmpty {
						Text("Suggestions")
							.font(.headline)
							.accessibilityAddTraits(.isHeader)
						ForEach(model.suggestions) { suggestion in
							Button(suggestion.label) { accept(suggestion) }
						}
					}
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
					if model.poll == nil {
						Button("Add poll") { model.addPoll() }
							.disabled(!model.canAddPoll)
					}
				}
				if let poll = model.poll {
					pollSection(poll)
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
					Toggle("Post later", isOn: Binding(
						get: { model.scheduledAt != nil },
						set: { model.scheduledAt = $0 ? (model.scheduledAt ?? model.earliestSchedule.addingTimeInterval(55 * 60)) : nil }
					))
					if let scheduledAt = model.scheduledAt {
						DatePicker("Post at", selection: Binding(
							get: { scheduledAt },
							set: { model.scheduledAt = $0 }
						), in: model.earliestSchedule...)
					}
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
					Button(model.scheduledAt != nil ? "Schedule" : (model.replyTo == nil ? "Post" : "Reply"), action: send)
						.disabled(!model.canSend)
				}
			}
			.confirmationDialog("Discard this post?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
				Button("Discard", role: .destructive) { dismiss() }
				Button("Keep writing", role: .cancel) {}
			}
			.interactiveDismissDisabled(hasWritten)
			.onChange(of: selection) { reportCursor() }
			.onChange(of: model.text) { reportCursor() }
			// Once per word: the list appears right after the text.
			.onChange(of: model.suggestions.isEmpty) { _, isEmpty in
				if !isEmpty {
					AccessibilityNotification.Announcement("Suggestions below.").post()
				}
			}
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
					feedback?.failed()
					AccessibilityNotification.Announcement(message).post()
				}
			}
			.task {
				// Set right away, the focus is dropped before the sheet is up.
				try? await Task.sleep(for: .milliseconds(500))
				textFocused = true
				// A multi-line field puts the cursor at the start; a reply
				// begins after the mentions it starts with.
				selection = TextSelection(insertionPoint: model.text.endIndex)
				await model.loadLimits()
			}
		}
	}

	/// A picture: its heading, its description, and buttons to move or
	/// remove it.
	/// The options, then whether several can be chosen and how long it runs.
	private func pollSection(_ poll: PollDraft) -> some View {
		Section {
			Text("Poll")
				.font(.headline)
				.accessibilityAddTraits(.isHeader)
			ForEach(poll.options.indices, id: \.self) { index in
				HStack {
					TextField("Option \(index + 1)", text: Binding(
						get: { model.poll?.options.indices.contains(index) == true ? model.poll?.options[index] ?? "" : "" },
						set: { text in
							if model.poll?.options.indices.contains(index) == true {
								model.poll?.options[index] = text
							}
						}
					))
					.accessibilityActions {
						if poll.options.count > 2 {
							Button("Remove option") { model.removePollOption(at: index) }
						}
					}
					if poll.options.count > 2 {
						Button {
							model.removePollOption(at: index)
						} label: {
							Image(systemName: "minus.circle")
								.frame(minWidth: 44, minHeight: 44)
						}
						.buttonStyle(.borderless)
						// VoiceOver has the same as an action on the field.
						.accessibilityHidden(true)
					}
				}
			}
			Button("Add option") { model.addPollOption() }
				.disabled(!model.canAddPollOption)
			Toggle("Allow choosing several", isOn: Binding(
				get: { model.poll?.multiple ?? false },
				set: { model.poll?.multiple = $0 }
			))
			Picker("Ends after", selection: Binding(
				get: { model.poll?.duration ?? poll.duration },
				set: { model.poll?.duration = $0 }
			)) {
				ForEach(model.pollDurations) { duration in
					Text(duration.name).tag(duration)
				}
			}
			.pickerStyle(.menu)
			Button("Remove poll") { model.poll = nil }
				.foregroundStyle(Color.destructive)
		}
	}

	private var placeholder: String {
		if model.replyTo != nil {
			return "Your reply"
		}
		return model.quoting == nil ? "What's on your mind?" : "Your words about it"
	}

	/// Tells the model where the cursor is, as a character offset.
	private func reportCursor() {
		guard case .selection(let range) = selection?.indices else {
			model.cursorMoved(to: model.text.count)
			return
		}
		let end = min(range.upperBound, model.text.endIndex)
		model.cursorMoved(to: model.text.distance(from: model.text.startIndex, to: end))
	}

	/// Puts the suggestion in the text and goes back to typing after it.
	private func accept(_ suggestion: ComposeSuggestion) {
		guard let cursor = model.accept(suggestion) else { return }
		let offset = min(cursor, model.text.count)
		selection = TextSelection(insertionPoint: model.text.index(model.text.startIndex, offsetBy: offset))
		textFocused = true
	}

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
			let sent = await model.send()
			let done: String
			if case .scheduled(let date) = model.phase {
				done = "Scheduled for \(date.formatted(date: .abbreviated, time: .shortened))."
			} else if sent != nil {
				done = model.replyTo == nil ? "Posted." : "Reply sent."
			} else {
				return
			}
			feedback?.sent()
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
