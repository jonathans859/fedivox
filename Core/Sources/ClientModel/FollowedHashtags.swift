import Foundation
import MastodonAPI
import Observation

/// The hashtags you follow: following more and unfollowing them.
@MainActor
@Observable
public final class FollowedHashtags {
	public private(set) var tags: [Tag] = []
	public private(set) var phase: FilterManager.Phase = .loading
	private let client: MastodonClient

	public init(client: MastodonClient) {
		self.client = client
	}

	public func load() async {
		do {
			tags = try await client.followedHashtags().sorted(by: Self.byName)
			phase = .loaded
		} catch is CancellationError {
		} catch {
			phase = .failed(FilterManager.message(error))
		}
	}

	/// "#Swift", "swift" or " #swift " all follow #swift. Answers what to say.
	public func follow(_ typed: String) async -> String {
		let name = typed.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
		guard !name.isEmpty, !name.contains(where: \.isWhitespace) else { return "Couldn't follow it. Type one hashtag, without spaces." }
		if let known = tags.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
			return "You already follow #\(known.name)."
		}
		do {
			let tag = try await client.followHashtag(name)
			tags = (tags + [tag]).sorted(by: Self.byName)
			return "Following #\(tag.name)."
		} catch {
			return "Couldn't follow #\(name). \(FilterManager.message(error))"
		}
	}

	public func unfollow(_ tag: Tag) async -> String {
		do {
			_ = try await client.unfollowHashtag(tag.name)
			tags.removeAll { $0.name == tag.name }
			return "Unfollowed #\(tag.name)."
		} catch {
			return "Couldn't unfollow #\(tag.name). \(FilterManager.message(error))"
		}
	}

	static func byName(_ a: Tag, _ b: Tag) -> Bool {
		a.name.localizedStandardCompare(b.name) == .orderedAscending
	}
}
