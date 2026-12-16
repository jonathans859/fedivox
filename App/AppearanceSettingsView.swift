import ClientModel
import SwiftUI

/// How posts read: times, content warnings, names, and the templates that
/// decide what VoiceOver reads for each item.
struct AppearanceSettingsView: View {
	@Bindable var appearance: PostAppearance

	var body: some View {
		Form {
			Picker("Times", selection: $appearance.text.timeFormat) {
				Text("Relative, like 4 minutes ago").tag(TimeFormat.relative)
				Text("Date and time").tag(TimeFormat.absolute)
			}
			.pickerStyle(.menu)
			Picker("Posts with a content warning", selection: $appearance.text.contentWarnings) {
				Text("Only the warning").tag(ContentWarningDisplay.warningOnly)
				Text("The warning, then the text").tag(ContentWarningDisplay.warningAndText)
				Text("The text, without the warning").tag(ContentWarningDisplay.textOnly)
			}
			.pickerStyle(.menu)
			Picker("Custom emoji in names", selection: $appearance.text.emojiInNames) {
				Text("Leave them out").tag(EmojiInNames.remove)
				Text("Read as words").tag(EmojiInNames.readAsWords)
				Text("Keep as written").tag(EmojiInNames.keep)
			}
			.pickerStyle(.menu)
			Toggle("Read posts in their own language", isOn: $appearance.readsPostLanguage)
			NavigationLink("Nicknames") {
				NicknamesView(appearance: appearance)
			}
			ForEach(TemplateKind.allCases, id: \.self) { kind in
				NavigationLink("\(kind.name) template") {
					TemplateBuilderView(kind: kind, appearance: appearance)
				}
			}
		}
		.navigationTitle("Appearance")
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// Your nicknames for people, each with Remove. They're given from a
/// profile's More menu.
private struct NicknamesView: View {
	let appearance: PostAppearance
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	var body: some View {
		List {
			if appearance.text.nicknames.isEmpty {
				Text("No nicknames yet. Give one from a profile's More actions menu.")
			}
			ForEach(appearance.text.nicknames.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }, id: \.key) { key, nickname in
				VStack(alignment: .leading, spacing: 2) {
					Text(nickname)
					Text("@" + key)
						.font(.subheadline)
				}
				.accessibilityElement(children: .combine)
				.accessibilityAction(named: "Remove") { remove(key) }
				.swipeActions {
					if !voiceOverEnabled {
						Button("Remove", role: .destructive) { remove(key) }
					}
				}
			}
		}
		.navigationTitle("Nicknames")
		.navigationBarTitleDisplayMode(.inline)
	}

	private func remove(_ key: String) {
		appearance.text.nicknames[key] = nil
		AccessibilityNotification.Announcement("Removed.").post()
	}
}
