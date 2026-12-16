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
			Picker("Read posts in their own language", selection: $appearance.postLanguage) {
				ForEach(PostLanguageReading.allCases, id: \.self) { reading in
					Text(reading.name).tag(reading)
				}
			}
			.pickerStyle(.menu)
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
