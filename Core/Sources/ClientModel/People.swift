import Foundation
import MastodonAPI

/// Who a profile screen is for. Accounts from another server's lists have no
/// id on your server yet, so they're found by their full handle.
public struct ProfileTarget: Hashable, Sendable {
	/// The account's id on your server, when known.
	public var id: String?
	/// `alice` on your server, `alice@other.example` elsewhere.
	public var acct: String
	/// A copy to show while the profile loads.
	public var account: Account?

	public init(id: String?, acct: String, account: Account?) {
		self.id = id
		self.acct = acct
		self.account = account
	}

	/// An account as your server sent it.
	public static func local(_ account: Account) -> ProfileTarget {
		ProfileTarget(id: account.id, acct: account.acct, account: account)
	}

	public static func mention(_ mention: Mention) -> ProfileTarget {
		ProfileTarget(id: mention.id, acct: mention.acct, account: nil)
	}

	/// An account as another server sent it: its id means nothing here.
	public static func remote(_ account: Account, server: String) -> ProfileTarget {
		var copy = account
		if !copy.acct.contains("@") {
			copy.acct = "\(copy.acct)@\(server)"
		}
		return ProfileTarget(id: nil, acct: copy.acct, account: copy)
	}
}

/// Someone a post involves, to open their profile.
public struct PersonChoice: Hashable, Sendable {
	/// "Alice, author", "Bob, boosted it", "carol@other.example, mentioned".
	public var label: String
	public var target: ProfileTarget

	/// The author, the booster and everyone mentioned, each once. For a
	/// notification about the post, who did it comes first ("Bob, boosted
	/// your post").
	public static func people(in status: Status, notification: MastodonNotification? = nil, settings: TextSettings) -> [PersonChoice] {
		let shown = status.displayed
		var seen: Set<String> = []
		var choices: [PersonChoice] = []
		func add(_ label: String, _ target: ProfileTarget) {
			guard let id = target.id, seen.insert(id).inserted else { return }
			choices.append(PersonChoice(label: label, target: target))
		}
		if let notification {
			let actor = notification.account
			let name = SpokenText.name(actor.displayName, username: actor.username, emoji: settings.emojiInNames)
			add("\(name), \(PostVariables.action(notification.type))", .local(actor))
		}
		let author = SpokenText.name(shown.account.displayName, username: shown.account.username, emoji: settings.emojiInNames)
		add("\(author), author", .local(shown.account))
		if status.reblog != nil {
			let booster = SpokenText.name(status.account.displayName, username: status.account.username, emoji: settings.emojiInNames)
			add("\(booster), boosted it", .local(status.account))
		}
		for mention in shown.mentions {
			add("\(mention.acct), mentioned", .mention(mention))
		}
		return choices
	}
}

extension Account {
	/// The profile picture, or nil for the server's default one, so the app
	/// can draw its own placeholder.
	public var pictureURL: URL? {
		guard let url = avatarStatic ?? avatar, !url.path.hasSuffix("/missing.png") else { return nil }
		return url
	}

	/// The header image, or nil for the server's default one.
	public var headerURL: URL? {
		guard let url = headerStatic ?? header, !url.path.hasSuffix("/missing.png") else { return nil }
		return url
	}
}
