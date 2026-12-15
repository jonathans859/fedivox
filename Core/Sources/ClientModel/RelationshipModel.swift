import Foundation
import MastodonAPI
import Observation

/// How you and someone else are connected, and what you can change about
/// it from their profile: follow, boosts, notifications, mute, block.
@MainActor
@Observable
public final class RelationshipModel {
	public enum Command: Hashable, Sendable {
		case follow
		case unfollow
		case cancelRequest
		case showBoosts
		case hideBoosts
		case notify
		case stopNotifying
		case mute
		case unmute
		case block
		case unblock
	}

	public private(set) var relationship: Relationship?
	public private(set) var isWorking = false

	/// Their name as it's spoken, for "You follow Alice."
	public let name: String
	/// Following them needs their approval.
	public let locked: Bool
	private let accountID: String
	private let services: Services

	/// How the model reaches the server, so tests can stand in for it.
	public struct Services: Sendable {
		public var load: @Sendable (String) async throws -> Relationship?
		public var follow: @Sendable (_ id: String, _ reblogs: Bool?, _ notify: Bool?) async throws -> Relationship
		public var perform: @Sendable (AccountAction, String) async throws -> Relationship

		public init(
			load: @escaping @Sendable (String) async throws -> Relationship?,
			follow: @escaping @Sendable (_ id: String, _ reblogs: Bool?, _ notify: Bool?) async throws -> Relationship,
			perform: @escaping @Sendable (AccountAction, String) async throws -> Relationship
		) {
			self.load = load
			self.follow = follow
			self.perform = perform
		}

		public static func live(_ client: MastodonClient) -> Services {
			Services(
				load: { try await client.relationship(accountID: $0) },
				follow: { try await client.follow(accountID: $0, reblogs: $1, notify: $2) },
				perform: { try await client.perform($0, accountID: $1) }
			)
		}
	}

	/// `account` must be your server's copy: its id is what the server knows.
	public init(account: Account, settings: TextSettings, services: Services) {
		accountID = account.id
		name = SpokenText.name(account.displayName, username: account.username, emoji: settings.emojiInNames)
		locked = account.locked
		self.services = services
	}

	public convenience init(account: Account, settings: TextSettings, client: MastodonClient) {
		self.init(account: account, settings: settings, services: .live(client))
	}

	/// Reads the relationship. A failure leaves the actions out, which
	/// would otherwise guess.
	public func load() async {
		relationship = try? await services.load(accountID)
	}

	// MARK: What's offered

	/// The main button: follow, unfollow, withdraw a request, or unblock.
	public var primary: Command? {
		guard let relationship else { return nil }
		if relationship.blocking == true { return .unblock }
		if relationship.requested == true { return .cancelRequest }
		if relationship.following == true { return .unfollow }
		return .follow
	}

	/// The rest, in the order they're offered.
	public var more: [Command] {
		guard let relationship else { return [] }
		var commands: [Command] = []
		if relationship.following == true {
			commands.append(relationship.showingReblogs == false ? .showBoosts : .hideBoosts)
			commands.append(relationship.notifying == true ? .stopNotifying : .notify)
		}
		commands.append(relationship.muting == true ? .unmute : .mute)
		if primary != .unblock {
			commands.append(.block)
		}
		return commands
	}

	public func title(_ command: Command) -> String {
		switch command {
		case .follow: locked ? "Request to follow" : "Follow"
		case .unfollow: "Unfollow"
		case .cancelRequest: "Withdraw follow request"
		case .showBoosts: "Show boosts"
		case .hideBoosts: "Hide boosts"
		case .notify: "Notify me of new posts"
		case .stopNotifying: "Stop notifying me of new posts"
		case .mute: "Mute"
		case .unmute: "Unmute"
		case .block: "Block"
		case .unblock: "Unblock"
		}
	}

	/// "Follows you. Boosts hidden.", or nil when there's nothing to say.
	public var status: String? {
		guard let relationship else { return nil }
		var parts: [String] = []
		if relationship.blockedBy == true { parts.append("Blocks you.") }
		if relationship.followedBy == true { parts.append("Follows you.") }
		if relationship.requestedBy == true { parts.append("Asked to follow you.") }
		if relationship.requested == true { parts.append("Follow request sent.") }
		if relationship.following == true {
			if relationship.showingReblogs == false { parts.append("Boosts hidden.") }
			if relationship.notifying == true { parts.append("Notifying you of new posts.") }
		}
		if relationship.muting == true { parts.append("Muted.") }
		if relationship.blocking == true { parts.append("Blocked.") }
		if relationship.domainBlocking == true { parts.append("Their server is blocked.") }
		return parts.isEmpty ? nil : parts.joined(separator: " ")
	}

	// MARK: Doing it

	/// What running a command did.
	public struct Outcome: Sendable, Equatable {
		/// The result, or why it failed, as a sentence to announce.
		public var message: String
		public var succeeded: Bool
	}

	/// Runs a command.
	public func run(_ command: Command) async -> Outcome {
		guard !isWorking else { return Outcome(message: "", succeeded: false) }
		isWorking = true
		defer { isWorking = false }
		do {
			let updated: Relationship
			switch command {
			case .follow: updated = try await services.follow(accountID, nil, nil)
			case .showBoosts: updated = try await services.follow(accountID, true, nil)
			case .hideBoosts: updated = try await services.follow(accountID, false, nil)
			case .notify: updated = try await services.follow(accountID, nil, true)
			case .stopNotifying: updated = try await services.follow(accountID, nil, false)
			case .unfollow, .cancelRequest: updated = try await services.perform(.unfollow, accountID)
			case .mute: updated = try await services.perform(.mute, accountID)
			case .unmute: updated = try await services.perform(.unmute, accountID)
			case .block: updated = try await services.perform(.block, accountID)
			case .unblock: updated = try await services.perform(.unblock, accountID)
			}
			relationship = updated
			return Outcome(message: result(of: command, now: updated), succeeded: true)
		} catch {
			if let error = error as? MastodonError {
				return Outcome(message: error.message, succeeded: false)
			}
			return Outcome(message: "Couldn't \(title(command).lowercased()). Try again.", succeeded: false)
		}
	}

	private func result(of command: Command, now relationship: Relationship) -> String {
		switch command {
		case .follow:
			if relationship.requested == true { return "Follow request sent to \(name)." }
			return "You follow \(name)."
		case .unfollow: return "You no longer follow \(name)."
		case .cancelRequest: return "Follow request withdrawn."
		case .showBoosts: return "Boosts from \(name) show in your home timeline."
		case .hideBoosts: return "Boosts from \(name) are hidden from your home timeline."
		case .notify: return "You'll be notified when \(name) posts."
		case .stopNotifying: return "You won't be notified when \(name) posts."
		case .mute: return "\(name) muted."
		case .unmute: return "\(name) unmuted."
		case .block: return "\(name) blocked."
		case .unblock: return "\(name) unblocked."
		}
	}
}
