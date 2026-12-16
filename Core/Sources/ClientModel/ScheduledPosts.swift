import Foundation
import MastodonAPI
import Observation

/// Posts waiting to be published, soonest first: rescheduling and
/// cancelling them.
@MainActor
@Observable
public final class ScheduledPosts {
	public private(set) var posts: [ScheduledStatus] = []
	public private(set) var phase: FilterManager.Phase = .loading
	private let client: MastodonClient

	public init(client: MastodonClient) {
		self.client = client
	}

	public func load() async {
		do {
			posts = try await client.scheduledStatuses().sorted { $0.scheduledAt < $1.scheduledAt }
			phase = .loaded
		} catch is CancellationError {
		} catch {
			phase = .failed(FilterManager.message(error))
		}
	}

	/// "Hello everyone", or "Picture post" when there's no text.
	public static func title(of post: ScheduledStatus) -> String {
		let text = post.params.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		if !text.isEmpty { return text }
		return (post.mediaAttachments?.isEmpty ?? true) ? "Empty post" : "Post with media"
	}

	/// "Posts Dec 17, 2026 at 9:00 AM, followers only."
	public static func when(_ post: ScheduledStatus) -> String {
		var line = "Posts \(post.scheduledAt.formatted(date: .abbreviated, time: .shortened))"
		if let visibility = post.params.visibility, visibility != .public,
			let name = ComposeModel.visibilities.first(where: { $0.0 == visibility })?.1 {
			line += ", \(name.lowercased())"
		}
		return line + "."
	}

	/// Answers what to say.
	public func reschedule(_ post: ScheduledStatus, to date: Date) async -> String {
		do {
			let changed = try await client.reschedule(id: post.id, at: date)
			posts = posts.map { $0.id == post.id ? changed : $0 }.sorted { $0.scheduledAt < $1.scheduledAt }
			return "Now posts \(changed.scheduledAt.formatted(date: .abbreviated, time: .shortened))."
		} catch {
			return "Couldn't reschedule it. \(FilterManager.message(error))"
		}
	}

	public func cancel(_ post: ScheduledStatus) async -> String {
		do {
			try await client.cancelScheduled(id: post.id)
			posts.removeAll { $0.id == post.id }
			return "Cancelled."
		} catch {
			return "Couldn't cancel it. \(FilterManager.message(error))"
		}
	}
}
