import ClientModel
import MastodonAPI
import SwiftUI

/// A screen that can be opened from a post, a profile or a list.
enum Route: Hashable {
	/// The post's details on their own; `fromThread` when opened from its
	/// thread, which then isn't offered again.
	case post(Status, fromThread: Bool = false)
	/// The post in its thread.
	case thread(Status)
	case profile(ProfileTarget)
	/// Who boosted the post.
	case boostedBy(Status)
	/// Who favourited the post.
	case favouritedBy(Status)
	/// Who follows the account.
	case followers(Account)
	/// Whom the account follows.
	case following(Account)
	/// A timeline from the Timelines tab that has no tab of its own.
	case timeline(AppTab)
}

/// The screen for a route.
struct RouteDestination: View {
	let route: Route
	let client: MastodonClient

	var body: some View {
		switch route {
		case .post(let status, let fromThread):
			PostDetailView(status: status, client: client, offersThread: !fromThread)
		case .thread(let status):
			ThreadView(status: status, client: client)
		case .profile(let target):
			ProfileView(target: target, client: client)
		case .boostedBy(let status):
			AccountListView(title: "Boosted by", model: .reaction(.boosts, to: status, client: client), client: client)
		case .favouritedBy(let status):
			AccountListView(title: "Favourited by", model: .reaction(.favourites, to: status, client: client), client: client)
		case .followers(let account):
			AccountListView(title: "Followers", model: .follows(.followers, of: account, client: client), client: client)
		case .following(let account):
			AccountListView(title: "Following", model: .follows(.following, of: account, client: client), client: client)
		case .timeline(let tab):
			TimelineScreen(tab: tab, client: client)
		}
	}
}

extension View {
	/// Opens routes set on `route` with the screen for each.
	func routes(_ route: Binding<Route?>, client: MastodonClient) -> some View {
		navigationDestination(item: route) { RouteDestination(route: $0, client: client) }
	}
}
