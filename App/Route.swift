import ClientModel
import MastodonAPI
import SwiftUI

/// A screen that can be opened from a post, a profile or a list.
enum Route: Hashable {
	case post(Status)
	/// The account when it's known already, so the profile shows at once.
	case profile(id: String, account: Account?)
	case boostedBy(statusID: String)
	case favouritedBy(statusID: String)
}

/// The screen for a route.
struct RouteDestination: View {
	let route: Route
	let client: MastodonClient

	var body: some View {
		switch route {
		case .post(let status):
			PostDetailView(status: status, client: client)
		case .profile(let id, let account):
			ProfileView(accountID: id, account: account, client: client)
		case .boostedBy(let statusID):
			AccountListView(title: "Boosted by", model: .boosted(statusID: statusID, client: client), client: client)
		case .favouritedBy(let statusID):
			AccountListView(title: "Favourited by", model: .favourited(statusID: statusID, client: client), client: client)
		}
	}
}

extension View {
	/// Opens routes set on `route` with the screen for each.
	func routes(_ route: Binding<Route?>, client: MastodonClient) -> some View {
		navigationDestination(item: route) { RouteDestination(route: $0, client: client) }
	}
}
