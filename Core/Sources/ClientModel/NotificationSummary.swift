import Foundation
import MastodonAPI

/// What a notification's row shows on screen: who did what, when, and the
/// post it's about. VoiceOver reads the notification template instead.
public struct NotificationSummary: Sendable, Hashable {
	/// "Alice favourited your post".
	public var line: String
	/// "Alice".
	public var actorName: String
	/// "now", "4m", "3h", "2d", then the day.
	public var time: String
	/// A symbol for the kind: a star for favourites, and so on.
	public var systemImage: String
	/// Who did it.
	public var picture: URL?
	public var initial: String
	/// The post, for notifications about one.
	public var post: PostSummary?

	public init(notification: MastodonNotification, in environment: TextEnvironment) {
		let actor = notification.account
		let name = SpokenText.name(actor.displayName, username: actor.username, emoji: environment.settings.emojiInNames)
		actorName = name
		line = "\(name) \(PostVariables.action(notification.type))"
		time = PostSummary.shortTime(notification.createdAt, in: environment)
		systemImage = Self.systemImage(notification.type)
		picture = actor.pictureURL
		initial = name.first.map { String($0).uppercased() } ?? "?"
		post = notification.status.map { PostSummary(status: $0, in: environment) }
	}

	static func systemImage(_ kind: MastodonNotification.Kind) -> String {
		switch kind {
		case .mention: "at"
		case .status: "bell"
		case .reblog: "arrow.2.squarepath"
		case .follow: "person.badge.plus"
		case .followRequest: "person.badge.clock"
		case .favourite: "star.fill"
		case .poll: "chart.bar"
		case .update, .quotedUpdate: "pencil"
		case .quote: "quote.bubble"
		default: "bell"
		}
	}
}
