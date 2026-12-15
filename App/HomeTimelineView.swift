import ClientModel
import MastodonAPI
import SwiftUI

/// The home timeline: posts from the people you follow.
struct HomeTimelineView: View {
	let account: SignedInAccount
	let services: AppServices
	@State private var timeline: TimelineModel
	private let client: MastodonClient

	init(account: SignedInAccount, services: AppServices) {
		self.account = account
		self.services = services
		let client = account.client(transport: services.transport, userAgent: services.userAgent)
		self.client = client
		_timeline = State(initialValue: TimelineModel(home: client))
	}

	var body: some View {
		StatusTimelineView(timeline: timeline, client: client)
			.navigationTitle("Home")
		.accountToolbar(account, services: services, newPost: true)
	}
}
