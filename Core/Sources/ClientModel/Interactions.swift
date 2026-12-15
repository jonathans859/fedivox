import Foundation
import MastodonAPI
import Observation

/// Favourite, boost and bookmark: the three things one tap does to a post.
public enum Interaction: Sendable, CaseIterable {
	case favourite, boost, bookmark

	/// The name of the action that does it or undoes it: "Favourite",
	/// "Remove favourite".
	public func actionName(isOn: Bool) -> String {
		switch (self, isOn) {
		case (.favourite, false): "Favourite"
		case (.favourite, true): "Remove favourite"
		case (.boost, false): "Boost"
		case (.boost, true): "Remove boost"
		case (.bookmark, false): "Bookmark"
		case (.bookmark, true): "Remove bookmark"
		}
	}

	/// What happened, for VoiceOver: "Favourited."
	func done(isOn: Bool) -> String {
		switch (self, isOn) {
		case (.favourite, true): "Favourited."
		case (.favourite, false): "Favourite removed."
		case (.boost, true): "Boosted."
		case (.boost, false): "Boost removed."
		case (.bookmark, true): "Bookmarked."
		case (.bookmark, false): "Bookmark removed."
		}
	}

	func request(isOn: Bool) -> StatusAction {
		switch (self, isOn) {
		case (.favourite, true): .favourite
		case (.favourite, false): .unfavourite
		case (.boost, true): .reblog
		case (.boost, false): .unreblog
		case (.bookmark, true): .bookmark
		case (.bookmark, false): .unbookmark
		}
	}

	/// "Couldn't favourite this post."
	func failed(isOn: Bool) -> String {
		switch (self, isOn) {
		case (.favourite, true): "Couldn't favourite this post."
		case (.favourite, false): "Couldn't remove the favourite."
		case (.boost, true): "Couldn't boost this post."
		case (.boost, false): "Couldn't remove the boost."
		case (.bookmark, true): "Couldn't bookmark this post."
		case (.bookmark, false): "Couldn't remove the bookmark."
		}
	}
}

/// What you've favourited, boosted and bookmarked in this session, shared by
/// every screen of one account, so a post reads the same in the timeline,
/// on its own screen and on a profile. Changes show at once and are undone
/// if the server refuses.
@MainActor
@Observable
public final class Interactions {
	private struct Flags: Equatable {
		var favourited: Bool
		var reblogged: Bool
		var bookmarked: Bool
	}

	/// By the id of the post itself (never of a boost of it).
	private var flags: [String: Flags] = [:]
	/// Goes up each time the server confirms a change, for feedback such
	/// as a vibration that follows every confirmed change in one place.
	public private(set) var confirmedCount = 0
	@ObservationIgnored private var pending: Set<String> = []
	@ObservationIgnored private let perform: @Sendable (StatusAction, String) async throws -> Status

	public init(perform: @escaping @Sendable (StatusAction, String) async throws -> Status) {
		self.perform = perform
	}

	public convenience init(client: MastodonClient) {
		self.init { action, id in try await client.perform(action, statusID: id) }
	}

	/// Only public and unlisted posts can be boosted; the server refuses
	/// followers-only and direct ones.
	public static func canBoost(_ status: Status) -> Bool {
		let visibility = status.displayed.visibility
		return visibility == .public || visibility == .unlisted
	}

	/// Whether it's on for this post (or the post a boost shows).
	public func isOn(_ interaction: Interaction, for status: Status) -> Bool {
		let shown = status.displayed
		let current = flags[shown.id] ?? Self.flags(of: shown)
		return switch interaction {
		case .favourite: current.favourited
		case .boost: current.reblogged
		case .bookmark: current.bookmarked
		}
	}

	/// The post with your changes applied: flags, and counts moved by one
	/// where a flag differs from what the server last said.
	public func applied(to status: Status) -> Status {
		guard status.reblog == nil else {
			var boost = status
			boost.reblog = Indirect(applied(to: status.displayed))
			return boost
		}
		guard let mine = flags[status.id] else { return status }
		var post = status
		let server = Self.flags(of: status)
		post.favouritesCount = Self.moved(status.favouritesCount, from: server.favourited, to: mine.favourited)
		post.reblogsCount = Self.moved(status.reblogsCount, from: server.reblogged, to: mine.reblogged)
		post.favourited = mine.favourited
		post.reblogged = mine.reblogged
		post.bookmarked = mine.bookmarked
		return post
	}

	/// Turns it on or off and tells the server. Returns what to say: what
	/// happened, or why it didn't. Nil while the same change is still on its
	/// way (a double tap).
	@discardableResult
	public func toggle(_ interaction: Interaction, on status: Status) async -> String? {
		let shown = status.displayed
		let key = "\(shown.id) \(interaction)"
		guard !pending.contains(key) else { return nil }
		pending.insert(key)
		defer { pending.remove(key) }

		let before = flags[shown.id] ?? Self.flags(of: shown)
		let turnOn = !isOn(interaction, for: shown)
		var after = before
		switch interaction {
		case .favourite: after.favourited = turnOn
		case .boost: after.reblogged = turnOn
		case .bookmark: after.bookmarked = turnOn
		}
		flags[shown.id] = after
		do {
			_ = try await perform(interaction.request(isOn: turnOn), shown.id)
			confirmedCount += 1
			return interaction.done(isOn: turnOn)
		} catch is CancellationError {
			flags[shown.id] = before
			return nil
		} catch {
			flags[shown.id] = before
			let reason = (error as? MastodonError)?.message ?? "Try again."
			return "\(interaction.failed(isOn: turnOn)) \(reason)"
		}
	}

	private static func flags(of status: Status) -> Flags {
		Flags(favourited: status.favourited ?? false, reblogged: status.reblogged ?? false, bookmarked: status.bookmarked ?? false)
	}

	private static func moved(_ count: Int, from server: Bool, to mine: Bool) -> Int {
		guard server != mine else { return count }
		return max(0, count + (mine ? 1 : -1))
	}
}
