import ClientModel
import SwiftUI

/// Settings › Tabs: the tab bar's order, and which tabs it has. Lists and
/// hashtags get tabs from the Timelines tab.
struct TabsSettingsView: View {
	@Bindable var settings: AppSettings
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

	/// The fixed timelines, for adding back what isn't a tab.
	private static let fixed: [AppTab] = [.home, .notifications, .mentions, .bookmarks, .favourites, .local, .federated]

	var body: some View {
		List {
			Section {
				heading("In the tab bar")
				ForEach(settings.tabs) { tab in
					row(tab)
				}
				.onMove { from, to in settings.tabs.move(fromOffsets: from, toOffset: to) }
			}
			let missing = Self.fixed.filter { !settings.hasTab($0) }
			if !missing.isEmpty {
				Section {
					heading("More tabs")
					ForEach(missing) { tab in
						Button {
							settings.toggleTab(tab)
							AccessibilityNotification.Announcement("\(tab.title) added as a tab.").post()
						} label: {
							Label("Add \(tab.title)", systemImage: tab.systemImage)
						}
					}
				}
			}
		}
		.navigationTitle("Tabs")
		.toolbar {
			if !voiceOverEnabled {
				EditButton()
			}
		}
	}

	private func row(_ tab: AppTab) -> some View {
		let position = (settings.tabs.firstIndex(of: tab) ?? 0) + 1
		return Label(tab.title, systemImage: tab.systemImage)
			.accessibilityElement(children: .ignore)
			.accessibilityLabel(tab.title)
			.accessibilityValue("\(position.formatted()) of \(settings.tabs.count.formatted())")
			// Listed in reverse: Move up, Move down, Remove tab.
			.accessibilityActions {
				if tab.isRemovable {
					Button("Remove tab") { remove(tab) }
				}
				if position < settings.tabs.count {
					Button("Move down") { move(tab, by: 1) }
				}
				if position > 1 {
					Button("Move up") { move(tab, by: -1) }
				}
			}
			.contextMenu {
				if !voiceOverEnabled {
					if position > 1 {
						Button("Move up") { move(tab, by: -1) }
					}
					if position < settings.tabs.count {
						Button("Move down") { move(tab, by: 1) }
					}
					if tab.isRemovable {
						Button("Remove tab", role: .destructive) { remove(tab) }
					}
				}
			}
	}

	private func move(_ tab: AppTab, by offset: Int) {
		if let position = settings.moveTab(tab, by: offset) {
			AccessibilityNotification.Announcement("Moved to \(position.formatted()) of \(settings.tabs.count.formatted()).").post()
		}
	}

	private func remove(_ tab: AppTab) {
		settings.toggleTab(tab)
		AccessibilityNotification.Announcement("\(tab.title) tab removed.").post()
	}

	private func heading(_ title: String) -> some View {
		Text(title)
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
	}
}
