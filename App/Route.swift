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
	/// Local, federated, a hashtag, a list, bookmarks, favourites.
	case timeline(StatusTimeline, title: String)
	/// Notifications that mention you.
	case mentions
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
		case .timeline(let timeline, let title):
			StatusTimelineScreen(timeline, title: title, client: client)
		case .mentions:
			MentionsScreen(client: client)
		}
	}
}

extension View {
	/// Opens routes set on `route` with the screen for each.
	func routes(_ route: Binding<Route?>, client: MastodonClient) -> some View {
		navigationDestination(item: route) { RouteDestination(route: $0, client: client) }
	}
}
