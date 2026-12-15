import ClientModel
import MastodonAPI
import SwiftUI

/// Text with its links, mentions and hashtags clickable where they stand.
/// VoiceOver lists them in the Links rotor while on the text. Mentions open
/// the profile and hashtags their timeline in the app; other links open in
/// the browser.
struct LinkedText: View {
	let text: PostText
	/// The post's mentions, to open a mention's profile directly.
	var mentions: [Mention] = []
	let navigate: (Route) -> Void

	var body: some View {
		Text(attributed)
			.fixedSize(horizontal: false, vertical: true)
			.environment(\.openURL, OpenURLAction { url in
				if let link = text.links.first(where: { $0.url == url }), let route = link.route(mentions: mentions) {
					navigate(route)
					return .handled
				}
				return .systemAction
			})
	}

	private var attributed: AttributedString {
		var result = AttributedString(text.text)
		for link in text.links {
			guard let url = link.url, let range = Range(link.range, in: result) else { continue }
			result[range].link = url
		}
		return result
	}

}

extension PostText.Link {
	/// Where the link goes in the app: a mention's profile, a hashtag's
	/// timeline. Nil for a web link, which opens in the browser.
	func route(mentions: [Mention]) -> Route? {
		switch kind {
		case .hashtag(let name):
			return .timeline(.hashtag(name))
		case .mention:
			return profile(mentions: mentions).map { .profile($0) }
		case .web:
			return nil
		}
	}

	/// A mention's profile: from the post's mention list, or from a profile
	/// address like https://example.social/@alice.
	private func profile(mentions: [Mention]) -> ProfileTarget? {
		guard let url else { return nil }
		if let mention = mentions.first(where: { $0.url == url }) {
			return .mention(mention)
		}
		guard let host = url.host(), url.path.hasPrefix("/@") else { return nil }
		let user = url.path.dropFirst(2).split(separator: "@").first.map(String.init) ?? ""
		guard !user.isEmpty, !user.contains("/") else { return nil }
		return ProfileTarget(id: nil, acct: "\(user)@\(host)", account: nil)
	}
}
