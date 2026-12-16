import ClientModel
import SwiftUI

/// Builds what VoiceOver reads for one kind of item from parts, or lets it
/// be written in the template language. A preview at the top reads like the
/// real thing.
struct TemplateBuilderView: View {
	@State private var builder: TemplateBuilder
	@State private var editing: TemplatePart?
	@State private var adding = false
	@State private var confirmingReset = false
	@AccessibilityFocusState private var focusedPart: UUID?

	init(kind: TemplateKind, appearance: PostAppearance) {
		_builder = State(initialValue: TemplateBuilder(kind: kind, appearance: appearance))
	}

	var body: some View {
		Form {
			Section {
				Text("Preview")
					.font(.headline)
					.accessibilityAddTraits(.isHeader)
				Picker("Sample", selection: $builder.sample) {
					ForEach(builder.samples) { sample in
						Text(sample.name).tag(sample)
					}
				}
				.pickerStyle(.menu)
				Text(builder.preview)
					.accessibilityLabel("Preview: \(builder.preview)")
			}
			switch builder.mode {
			case .parts:
				partsSection
			case .written:
				writtenSection
			}
			Section {
				Button("Reset to default", role: .destructive) {
					confirmingReset = true
				}
				.foregroundStyle(Color.destructive)
			}
		}
		.navigationTitle("\(builder.title) template")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			if builder.mode == .parts {
				EditButton()
			}
		}
		.sheet(item: $editing) { part in
			PartEditor(part: part, label: builder.label(for: part)) { builder.replace($0) }
		}
		.sheet(isPresented: $adding) {
			AddPartView(catalog: builder.catalog) { part in
				builder.add(part)
				AccessibilityNotification.Announcement("Added \(builder.label(for: part)) at the end.").post()
			}
		}
		.confirmationDialog("Reset the \(builder.title.lowercased()) template?", isPresented: $confirmingReset, titleVisibility: .visible) {
			Button("Reset", role: .destructive) { builder.resetToDefault() }
		}
	}

	private var partsSection: some View {
		Section {
			Text("Parts")
				.font(.headline)
				.accessibilityAddTraits(.isHeader)
			ForEach(builder.parts) { part in
				Button {
					editing = part
				} label: {
					Text(builder.label(for: part))
						.foregroundStyle(.primary)
				}
				.accessibilityFocused($focusedPart, equals: part.id)
				// Listed in reverse order of declaration: this reads Edit,
				// Move up, Move down, Delete.
				.accessibilityActions {
					Button("Delete") { delete(part) }
					Button("Move down") { move(part, by: 1) }
					Button("Move up") { move(part, by: -1) }
					Button("Edit") { editing = part }
				}
			}
			.onMove { builder.move(fromOffsets: $0, toOffset: $1) }
			.onDelete { offsets in
				for index in offsets.sorted(by: >) where builder.parts.indices.contains(index) {
					builder.remove(builder.parts[index].id)
				}
			}
			Button("Add part") { adding = true }
			Button("Write it by hand instead") { builder.writeByHand() }
		}
	}

	private var writtenSection: some View {
		Section {
			Text("Written template")
				.font(.headline)
				.accessibilityAddTraits(.isHeader)
			TextField("Template", text: $builder.source, axis: .vertical)
				.lineLimit(4...)
				.font(.body.monospaced())
				.autocorrectionDisabled()
				.textInputAutocapitalization(.never)
			if let problem = builder.problem {
				Text(problem)
			}
			Button("Use parts instead") { builder.useParts() }
		}
		// A mistake appears or changes as they type: say it once it settles.
		.onChange(of: builder.problem) { _, problem in
			if let problem {
				var text = AttributedString(problem)
				text.accessibilitySpeechAnnouncementPriority = .low
				AccessibilityNotification.Announcement(text).post()
			}
		}
	}

	private func move(_ part: TemplatePart, by offset: Int) {
		guard let position = builder.move(part.id, by: offset) else {
			AccessibilityNotification.Announcement(offset < 0 ? "Already first." : "Already last.").post()
			return
		}
		AccessibilityNotification.Announcement("Moved to position \(position.formatted()) of \(builder.parts.count.formatted()).").post()
		// VoiceOver stays where the part was; bring it along.
		Task {
			try? await Task.sleep(for: .milliseconds(300))
			focusedPart = part.id
		}
	}

	private func delete(_ part: TemplatePart) {
		let label = builder.label(for: part)
		builder.remove(part.id)
		AccessibilityNotification.Announcement("Deleted \(label).").post()
	}
}

/// Changes one part: the text around a field, the user's own text, or
/// which separator.
private struct PartEditor: View {
	@State var part: TemplatePart
	let label: String
	let save: (TemplatePart) -> Void
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			Form {
				switch part.kind {
				case .field(let name, let before, let after):
					TextField("Text before", text: Binding(
						get: { before },
						set: { part.kind = .field(name, before: $0, after: after) }
					))
					TextField("Text after", text: Binding(
						get: { after },
						set: { part.kind = .field(name, before: before, after: $0) }
					))
				case .text(let text):
					TextField("Text", text: Binding(
						get: { text },
						set: { part.kind = .text($0) }
					))
				case .separator(let separator):
					Picker("Separator", selection: Binding(
						get: { separator },
						set: { part.kind = .separator($0) }
					)) {
						ForEach(Separator.allCases, id: \.self) { choice in
							Text(choice.name).tag(choice)
						}
					}
					.pickerStyle(.inline)
				}
			}
			.navigationTitle(label)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
				ToolbarItem(placement: .confirmationAction) {
					Button("Done") {
						save(part)
						dismiss()
					}
				}
			}
		}
	}
}

/// Every part that can be added: the fields with what each holds, then
/// the user's own text and the separators, each under a heading.
private struct AddPartView: View {
	let catalog: [TemplateVariable]
	let add: (TemplatePart) -> Void
	@State private var ownText = ""
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			List {
				Section {
					Text("Fields")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					ForEach(catalog, id: \.name) { variable in
						Button {
							choose(variable.part)
						} label: {
							VStack(alignment: .leading, spacing: 2) {
								Text(TemplateBuilder.fieldName(variable.name))
									.foregroundStyle(.primary)
								Text(variable.summary)
									.font(.subheadline)
									.foregroundStyle(.primary)
							}
						}
						.accessibilityElement(children: .combine)
					}
				}
				Section {
					Text("Your own text")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					TextField("Text", text: $ownText)
					Button("Add text") { choose(.text(ownText)) }
						.disabled(ownText.trimmingCharacters(in: .whitespaces).isEmpty)
				}
				Section {
					Text("Separators")
						.font(.headline)
						.accessibilityAddTraits(.isHeader)
					ForEach(Separator.allCases, id: \.self) { separator in
						Button(separator.name) { choose(.separator(separator)) }
					}
				}
			}
			.navigationTitle("Add part")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Cancel") { dismiss() }
				}
			}
		}
	}

	private func choose(_ part: TemplatePart) {
		add(part)
		dismiss()
	}
}
