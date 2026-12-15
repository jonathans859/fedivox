import ClientModel
import MastodonAPI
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
	@Environment(\.dismiss) private var dismiss
	/// Called once the post is published.
	private let onSent: () -> Void

	init(model: ComposeModel, onSent: @escaping () -> Void = {}) {
		_model = State(initialValue: model)
		self.onSent = onSent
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

	/// More than the mentions a reply starts with.
	private var hasWritten: Bool {
		let started = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
		let mentionsOnly = started.split(separator: " ").allSatisfy { $0.hasPrefix("@") }
		return !started.isEmpty && !mentionsOnly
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
			onSent()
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
