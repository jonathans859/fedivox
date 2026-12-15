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
				link("Mentions", systemImage: "at", to: .mentions)
				link("Bookmarks", systemImage: "bookmark", to: .timeline(.bookmarks, title: "Bookmarks"))
				link("Favourites", systemImage: "star", to: .timeline(.favourites, title: "Favourites"))
				link("Local", systemImage: "building.2", to: .timeline(.local, title: "Local"))
				link("Federated", systemImage: "globe", to: .timeline(.federated, title: "Federated"))
			}
			if !directory.lists.isEmpty {
				Section {
					heading("Lists")
					ForEach(directory.lists) { list in
						link(list.title, systemImage: "list.bullet.rectangle", to: .timeline(.list(list.id), title: list.title))
					}
				}
			}
			if !directory.hashtags.isEmpty {
				Section {
					heading("Hashtags")
					ForEach(directory.hashtags, id: \.name) { tag in
						link("#\(tag.name)", systemImage: "number", to: .timeline(.hashtag(tag.name), title: "#\(tag.name)"))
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

	private func link(_ title: String, systemImage: String, to route: Route) -> some View {
		NavigationLink(value: route) {
			Label(title, systemImage: systemImage)
		}
	}

	/// A first-row heading: section headers fail the contrast audit, and
	/// this keeps rotor heading navigation.
	private func heading(_ title: String) -> some View {
		Text(title)
			.font(.headline)
			.accessibilityAddTraits(.isHeader)
	}
}
