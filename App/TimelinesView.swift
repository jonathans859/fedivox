import ClientModel
import MastodonAPI
import SwiftUI

/// The Timelines tab: every timeline in the person's order (Home,
/// Notifications, Mentions, Bookmarks, Favourites, Local, Federated, then
/// lists and followed hashtags). Each can have a tab of its own; the tab
/// bar shows them in this same order. Activating one with a tab switches
/// to it, the others open here.
struct TimelinesView: View {
	let account: SignedInAccount
	let services: AppServices
	let directory: TimelineDirectory
	@State private var route: Route?
	@Environment(\.selectTab) private var selectTab
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
	private let client: MastodonClient

	init(account: SignedInAccount, services: AppServices, directory: TimelineDirectory) {
		self.account = account
		self.services = services
		self.directory = directory
		client = account.client(transport: services.transport, userAgent: services.userAgent)
	}

	private var layout: TimelineLayout { services.layout(for: account) }

	var body: some View {
		List {
			Section {
				ForEach(layout.timelines) { tab in
					row(tab)
				}
				.onMove { layout.move(fromOffsets: $0, toOffset: $1) }
			}
			Section {
				NavigationLink {
					ListsView(client: client) { await reload() }
				} label: {
					Label("Manage lists", systemImage: "list.bullet")
				}
				NavigationLink {
					ScheduledPostsView(client: client)
				} label: {
					Label("Scheduled posts", systemImage: "calendar.badge.clock")
				}
			}
			if let problem = directory.problem {
				Section {
					Text(problem)
					Button("Try again") {
						Task { await reload() }
					}
				}
			}
		}
		.routes($route, client: client)
		.refreshable { await reload() }
		.navigationTitle("Timelines")
		.tabToolbar(editButton: true)
	}

	private func reload() async {
		await directory.load()
		if directory.problem == nil {
			layout.update(lists: directory.lists, hashtags: directory.hashtags)
		}
	}

	private func row(_ tab: AppTab) -> some View {
		let isTab = layout.hasTab(tab)
		let position = (layout.timelines.firstIndex(of: tab) ?? 0) + 1
		let tabAction = isTab ? "Remove tab" : "Add as tab"
		return Button {
			open(tab)
		} label: {
			HStack {
				Label(tab.title, systemImage: tab.systemImage)
				Spacer()
				// Said as the value instead.
				Text(isTab ? "Tab" : "")
					.font(.subheadline)
					.foregroundStyle(Color.subtle)
					.accessibilityHidden(true)
			}
			.contentShape(Rectangle())
		}
		.foregroundStyle(.primary)
		.accessibilityValue(value(tab, isTab: isTab))
		// Listed in reverse: Add as tab or Remove tab, Move up, Move down.
		.accessibilityActions {
			if position < layout.timelines.count {
				Button("Move down") { move(tab, by: 1) }
			}
			if position > 1 {
				Button("Move up") { move(tab, by: -1) }
			}
			Button(tabAction) { toggle(tab) }
		}
		.contextMenu {
			if !voiceOverEnabled {
				Button(tabAction) { toggle(tab) }
				if position > 1 {
					Button("Move up") { move(tab, by: -1) }
				}
				if position < layout.timelines.count {
					Button("Move down") { move(tab, by: 1) }
				}
			}
		}
	}

	/// "List, tab": what kind it is when the name doesn't say, and whether it
	/// has a tab.
	private func value(_ tab: AppTab, isTab: Bool) -> String {
		var parts: [String] = []
		if case .list = tab.kind {
			parts.append("List")
		}
		if isTab {
			parts.append("Tab")
		}
		return parts.joined(separator: ", ")
	}

	private func open(_ tab: AppTab) {
		if layout.hasTab(tab), let selectTab {
			selectTab(tab.id)
		} else {
			route = .timeline(tab)
		}
	}

	private func toggle(_ tab: AppTab) {
		let adding = !layout.hasTab(tab)
		layout.toggleTab(tab)
		AccessibilityNotification.Announcement(adding ? "\(tab.title) added as a tab." : "\(tab.title) tab removed.").post()
	}

	private func move(_ tab: AppTab, by offset: Int) {
		if let position = layout.move(tab, by: offset) {
			AccessibilityNotification.Announcement("Moved to \(position.formatted()) of \(layout.timelines.count.formatted()).").post()
		}
	}
}
