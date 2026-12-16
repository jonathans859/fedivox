import Foundation
import MastodonAPI

/// What can be done straight from a push notification, without opening
/// the app. The action identifiers are what the app registers with the
/// notification categories (see `MastodonPush.category` in WebPush).
public enum NotificationReaction: Equatable, Sendable {
	case reply(String)
	case favourite
	case boost
	case followBack
	case accept
	case decline

	public enum ID {
		public static let reply = "reply"
		public static let favourite = "favourite"
		public static let boost = "boost"
		public static let followBack = "followBack"
		public static let accept = "accept"
		public static let decline = "decline"
	}

	/// The reaction for a notification action; nil for opening the
	/// notification or dismissing it.
	public init?(actionIdentifier: String, text: String? = nil) {
		switch actionIdentifier {
		case ID.reply:
			guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
			self = .reply(text)
		case ID.favourite: self = .favourite
		case ID.boost: self = .boost
		case ID.followBack: self = .followBack
		case ID.accept: self = .accept
		case ID.decline: self = .decline
		default: return nil
		}
	}

	/// The title of the notification saying it didn't work.
	public var failureTitle: String {
		switch self {
		case .reply: "Your reply wasn't sent"
		case .favourite: "Couldn't favourite the post"
		case .boost: "Couldn't boost the post"
		case .followBack: "Couldn't follow back"
		case .accept: "Couldn't accept the follow request"
		case .decline: "Couldn't decline the follow request"
		}
	}
}

/// Why a reaction didn't happen, in words for a notification.
public struct ReactionFailed: Error, Equatable {
	public let message: String
}

@MainActor
public enum NotificationReactions {
	/// Carries out a reaction to Mastodon notification `notificationID`.
	/// The push only has the notification's id, so it's fetched first for
	/// the post or the account. A reply starts with the same mentions the
	/// app's reply screen would.
	public static func perform(_ reaction: NotificationReaction, notificationID: String, client: MastodonClient, ownAcct: String) async throws {
		let notification: MastodonNotification
		do {
			notification = try await client.notification(id: notificationID)
		} catch let error as MastodonError {
			throw ReactionFailed(message: error.message)
		}
		do {
			switch reaction {
			case .reply(let text):
				let post = try postOf(notification)
				let compose = ComposeModel(replyingTo: post, ownAcct: ownAcct, client: client)
				compose.text += text
				guard await compose.send() != nil else {
					if case .failed(let message) = compose.phase {
						throw ReactionFailed(message: message)
					}
					throw ReactionFailed(message: compose.invalidReason ?? "Try again in the app.")
				}
			case .favourite:
				_ = try await client.perform(.favourite, statusID: try postOf(notification).id)
			case .boost:
				_ = try await client.perform(.reblog, statusID: try postOf(notification).id)
			case .followBack:
				_ = try await client.follow(accountID: notification.account.id)
			case .accept:
				_ = try await client.acceptFollowRequest(accountID: notification.account.id)
			case .decline:
				_ = try await client.declineFollowRequest(accountID: notification.account.id)
			}
		} catch let error as MastodonError {
			throw ReactionFailed(message: error.message)
		}
	}

	private static func postOf(_ notification: MastodonNotification) throws -> Status {
		guard let status = notification.status else {
			throw ReactionFailed(message: "The post is gone.")
		}
		return status.displayed
	}
}
