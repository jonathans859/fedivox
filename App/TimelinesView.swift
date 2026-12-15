import ClientModel
import MastodonAPI
import SwiftUI

/// The Timelines tab: mentions, bookmarks, favourites, the local and
/// federated timelines, then your lists and followed hashtags. Each opens
/// as a timeline of its own.
struct TimelinesView: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var directory: TimelineDirectory
	@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
	private let client: MastodonClient

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		let client = account.client(transport: services.transport, userAgent: services.userAgent)
		self.client = client
		_directory = State(initialValue: TimelineDirectory(client: client))
	}

	var body: some View {
		List {
			Section {
				link(.mentions, to: .mentions)
				link(.bookmarks, to: .timeline(.bookmarks, title: "Bookmarks"))
				link(.favourites, to: .timeline(.favourites, title: "Favourites"))
				link(.local, to: .timeline(.local, title: "Local"))
				link(.federated, to: .timeline(.federated, title: "Federated"))
			}
			if !directory.lists.isEmpty {
				Section {
					heading("Lists")
					ForEach(directory.lists) { list in
						link(.list(list), to: .timeline(.list(list.id), title: list.title))
					}
				}
			}
			if !directory.hashtags.isEmpty {
				Section {
					heading("Hashtags")
					ForEach(directory.hashtags, id: \.name) { tag in
						link(.hashtag(tag.name), to: .timeline(.hashtag(tag.name), title: "#\(tag.name)"))
					}
				}
			}
			if let problem = directory.problem {
				Section {
					Text(problem)
					Button("Try again") {
						Task { await directory.load() }
					}
				}
			}
		}
		.navigationDestination(for: Route.self) { RouteDestination(route: $0, client: client) }
		.task { await directory.load() }
		.refreshable { await directory.load() }
		.navigationTitle("Timelines")
		.accountToolbar(account, services: services)
	}

	/// A timeline to open, which can also be given a tab of its own ("Tab"
	/// after its name when it has one).
	private func link(_ tab: AppTab, to route: Route) -> some View {
		let isTab = services.settings.hasTab(tab)
		let action = isTab ? "Remove tab" : "Add as tab"
		return NavigationLink(value: route) {
			HStack {
				Label(tab.title, systemImage: tab.systemImage)
				Spacer()
				if isTab {
					// Said as the value instead.
					Text("Tab")
						.font(.subheadline)
						.foregroundStyle(Color.subtle)
						.accessibilityHidden(true)
				}
			}
		}
		.accessibilityValue(isTab ? "Tab" : "")
		.accessibilityAction(named: action) { toggle(tab) }
		.contextMenu {
			if !voiceOverEnabled {
				Button(action) { toggle(tab) }
			}
		}
	}

	private func toggle(_ tab: AppTab) {
		let adding = !services.settings.hasTab(tab)
		services.settings.toggleTab(tab)
		AccessibilityNotification.Announcement(adding ? "\(tab.title) added as a tab." : "\(tab.title) tab removed.").post()
	}

	/// A first-row heading: section headers fail the contrast audit, and
	/// this keeps rotor heading navigation.
	private func heading(_ title: String) -> some View {
		Text(title)
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
	}
}
