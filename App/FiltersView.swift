import ClientModel
import MastodonAPI
import SwiftUI

/// Settings › Filters: where your filters are kept.
struct FilterPlacesView: View {
	let client: MastodonClient
	let local: LocalFilters

	var body: some View {
		List {
			NavigationLink("On your server") {
				FiltersView(manager: FilterManager(client: client), title: "Server filters")
			}
			NavigationLink("On this device") {
				FiltersView(manager: FilterManager(services: local.services), title: "Filters on this device")
			}
		}
		.navigationTitle("Filters")
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// Filters, on your server or this device. Each row opens it for
/// editing; Delete is an action on it.
struct FiltersView: View {
	let title: String
	@State private var manager: FilterManager
	@State private var editing: EditRequest?
	@State private var deleting: Filter?
	@Environment(\.feedback) private var feedback
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	/// A filter to edit, or a new one.
	struct EditRequest: Identifiable {
		let id = UUID()
		let filter: Filter?
	}

	init(manager: FilterManager, title: String) {
		self.title = title
		_manager = State(initialValue: manager)
	}

	var body: some View {
		content
			.navigationTitle(title)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						editing = EditRequest(filter: nil)
					} label: {
						Label("New filter", systemImage: "plus")
					}
				}
			}
			.task { await manager.load() }
			.sheet(item: $editing) { request in
				FilterEditView(editor: request.filter.map { FilterEditor(editing: $0) } ?? FilterEditor(), manager: manager)
			}
			.confirmationDialog("Delete \(deleting?.title ?? "the filter")?", isPresented: Binding(
				get: { deleting != nil },
				set: { if !$0 { deleting = nil } }
			), titleVisibility: .visible) {
				Button("Delete", role: .destructive) {
					if let filter = deleting {
						delete(filter)
					}
				}
			}
	}

	@ViewBuilder
	private var content: some View {
		switch manager.phase {
		case .loading:
			ProgressView("Loading filters…")
		case .failed(let message):
			ContentUnavailableView {
				Label("Couldn't load your filters", systemImage: "exclamationmark.triangle")
			} description: {
				Text(message)
			} actions: {
				Button("Try again") {
					Task { await manager.load() }
				}
			}
		case .loaded:
			if manager.filters.isEmpty {
				ContentUnavailableView("No filters", systemImage: "line.3.horizontal.decrease.circle", description: Text("Filters hide posts with words you choose."))
			} else {
				List(manager.filters) { filter in
					Button {
						editing = EditRequest(filter: filter)
					} label: {
						VStack(alignment: .leading, spacing: 2) {
							Text(filter.title)
								.font(.headline)
							Text(manager.summary(of: filter))
								.font(.subheadline)
						}
						.foregroundStyle(.primary)
					}
					.accessibilityElement(children: .combine)
					.accessibilityAction(named: "Delete") { deleting = filter }
					.swipeActions {
						if !voiceOverEnabled {
							Button("Delete", role: .destructive) { deleting = filter }
						}
					}
				}
			}
		}
	}

	private func delete(_ filter: Filter) {
		Task {
			if let problem = await manager.delete(filter) {
				feedback?.failed()
				AccessibilityNotification.Announcement(problem).post()
			} else {
				feedback?.done()
				AccessibilityNotification.Announcement("Deleted \(filter.title).").post()
			}
		}
	}
}

/// Adds or changes a filter: its name, words, where it applies, what it
/// does and when it ends.
private struct FilterEditView: View {
	@State var editor: FilterEditor
	let manager: FilterManager
	@State private var newKeyword = ""
	@State private var saving = false
	@State private var problem: String?
	@Environment(\.dismiss) private var dismiss
	@Environment(\.feedback) private var feedback

	var body: some View {
		NavigationStack {
			Form {
				Section {
					TextField("Name", text: $editor.title)
				}
				Section {
					Text("Words and phrases")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					ForEach(editor.keywords) { keyword in
						Toggle(isOn: Binding(
							get: { keyword.wholeWord },
							set: { editor.setWholeWord($0, for: keyword.id) }
						)) {
							Text(keyword.text)
						}
						.accessibilityValue(keyword.wholeWord ? "Whole word only" : "Also inside words")
						.accessibilityAction(named: "Remove") { remove(keyword) }
					}
					.onDelete { offsets in
						for index in offsets.sorted(by: >) where editor.keywords.indices.contains(index) {
							editor.removeKeyword(editor.keywords[index].id)
						}
					}
					TextField("Add a word or phrase", text: $newKeyword)
						.autocorrectionDisabled()
						.textInputAutocapitalization(.never)
						.onSubmit(addKeyword)
					Button("Add", action: addKeyword)
						.disabled(newKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
				}
				Section {
					Text("Where")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					ForEach(FilterContext.all, id: \.self) { context in
						Toggle(FilterEditor.contextName(context), isOn: Binding(
							get: { editor.contexts.contains(context) },
							set: { on in
								if on { editor.contexts.insert(context) } else { editor.contexts.remove(context) }
							}
						))
					}
				}
				Section {
					Picker("Matching posts are", selection: $editor.action) {
						ForEach(FilterEditor.actions, id: \.self) { action in
							Text(FilterEditor.actionName(action)).tag(action)
						}
					}
					.pickerStyle(.menu)
					Picker("Ends", selection: $editor.expiry) {
						ForEach(editor.expiryChoices, id: \.self) { expiry in
							Text(expiry.name).tag(expiry)
						}
					}
					.pickerStyle(.menu)
				}
				if let problem {
					Section {
						Text(problem)
					}
				}
			}
			.navigationTitle(editor.isNew ? "New filter" : editor.title)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Save", action: save)
						.disabled(saving)
				}
			}
		}
	}

	private func addKeyword() {
		let text = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !text.isEmpty else { return }
		let before = editor.keywords.count
		editor.addKeyword(text)
		newKeyword = ""
		AccessibilityNotification.Announcement(editor.keywords.count > before ? "Added \(text)." : "\(text) is already there.").post()
	}

	private func remove(_ keyword: FilterEditor.Keyword) {
		editor.removeKeyword(keyword.id)
		AccessibilityNotification.Announcement("Removed \(keyword.text).").post()
	}

	private func save() {
		saving = true
		Task {
			let failure = await manager.save(editor)
			saving = false
			if let failure {
				problem = failure
				feedback?.failed()
				AccessibilityNotification.Announcement(failure).post()
			} else {
				feedback?.done()
				dismiss()
			}
		}
	}
}
