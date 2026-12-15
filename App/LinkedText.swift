import ClientModel
import MastodonAPI
import SwiftUI

/// Text with its links, mentions and hashtags clickable where they stand.
/// VoiceOver lists them in the Links rotor while on the text. Mentions open
/// the profile in the app; everything else opens in the browser for now.
struct LinkedText: View {
	let text: PostText
	/// The post's mentions, to open a mention's profile directly.
	var mentions: [Mention] = []
	let navigate: (Route) -> Void

	var body: some View {
		Text(attributed)
			.fixedSize(horizontal: false, vertical: true)
			.environment(\.openURL, OpenURLAction { url in
				if let target = profile(for: url) {
					navigate(.profile(target))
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

	/// A mention's profile: from the post's mention list, or from a profile
	/// address like https://example.social/@alice.
	private func profile(for url: URL) -> ProfileTarget? {
		guard let link = text.links.first(where: { $0.url == url }), case .mention = link.kind else { return nil }
		if let mention = mentions.first(where: { $0.url == url }) {
			return .mention(mention)
		}
		guard let host = url.host(), url.path.hasPrefix("/@") else { return nil }
		let user = url.path.dropFirst(2).split(separator: "@").first.map(String.init) ?? ""
		guard !user.isEmpty, !user.contains("/") else { return nil }
		return ProfileTarget(id: nil, acct: "\(user)@\(host)", account: nil)
	}
}
