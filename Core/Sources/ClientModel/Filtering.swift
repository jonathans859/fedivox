import Foundation
import MastodonAPI

/// What your filters say about an item where it's shown.
public enum FilterVerdict: Sendable, Hashable {
	case show
	/// Shown behind a warning naming the filters, like "Spoilers".
	case warn(String)
	case hide

	/// Filters apply where their context matches and they haven't expired.
	/// Hiding wins over warning.
	public init(_ results: [FilterResult], in context: FilterContext?, now: Date) {
		guard let context else {
			self = .show
			return
		}
		let applying = results.map(\.filter).filter { filter in
			filter.context.contains(context) && (filter.expiresAt.map { $0 > now } ?? true)
		}
		if applying.contains(where: { $0.filterAction == .hide }) {
			self = .hide
		} else {
			var seen: Set<String> = []
			let titles = applying.filter { $0.filterAction == .warn && seen.insert($0.id).inserted }.map(\.title)
			self = titles.isEmpty ? .show : .warn(titles.formatted(.list(type: .and)))
		}
	}

	/// The warning's filter names, when it's one.
	public var warning: String? {
		if case .warn(let titles) = self { return titles }
		return nil
	}
}

extension Status {
	/// The filters that matched it or, for a boost, the boosted post.
	public var filterResults: [FilterResult] {
		(filtered ?? []) + (reblog?.value.filtered ?? [])
	}
}

extension MastodonNotification {
	public var filterResults: [FilterResult] { status?.filterResults ?? [] }
}

extension Conversation {
	public var filterResults: [FilterResult] { lastStatus?.filterResults ?? [] }
}
