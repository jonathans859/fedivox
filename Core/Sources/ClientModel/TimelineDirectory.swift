import Foundation
import MastodonAPI
import Observation

/// The other timelines, for the Timelines tab: the fixed ones, then the
/// account's lists and followed hashtags, loaded from the server.
@MainActor
@Observable
public final class TimelineDirectory {
	public private(set) var lists: [MastodonList] = []
	public private(set) var hashtags: [Tag] = []
	/// Why lists or hashtags couldn't be loaded, as a sentence.
	public private(set) var problem: String?
	public private(set) var isLoading = false
	private let client: MastodonClient

	public init(client: MastodonClient) {
		self.client = client
	}

	/// Loads lists and followed hashtags, sorted by name. One failing
	/// doesn't hide the other.
	public func load() async {
		isLoading = true
		defer { isLoading = false }
		async let lists = client.lists()
		async let hashtags = client.followedHashtags()
		var failures: [String] = []
		do {
			self.lists = try await lists.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
		} catch {
			failures.append(TimelineModel.message(for: error, loading: "your lists"))
		}
		do {
			self.hashtags = try await hashtags.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
		} catch {
			failures.append(TimelineModel.message(for: error, loading: "your hashtags"))
		}
		problem = failures.first
	}
}
