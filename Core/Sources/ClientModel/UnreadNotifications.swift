import Foundation
import MastodonAPI
import Observation

/// How many notifications haven't been read, for the tab's badge. Counted by
/// the server against the notifications marker, so reading them in another
/// app counts too. Servers before Mastodon 4.3 can't count: then it's nil
/// and there's no badge.
@MainActor
@Observable
public final class UnreadNotifications {
	public private(set) var count: Int?
	private let fetch: @Sendable () async throws -> Int

	public init(fetch: @escaping @Sendable () async throws -> Int) {
		self.fetch = fetch
	}

	public convenience init(client: MastodonClient) {
		self.init(fetch: { try await client.unreadNotificationCount() })
	}

	/// Asks the server again. A failure keeps the last count, except on a
	/// server that can't count at all.
	public func refresh() async {
		do {
			count = try await fetch()
		} catch MastodonError.notFound {
			count = nil
		} catch {
		}
	}
}
