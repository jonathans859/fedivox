import MastodonAPI

/// Whether you may quote a post.
public enum QuotePermission: Sendable, Equatable {
	/// Quoting just works.
	case automatic
	/// The author approves each quote first.
	case manual
	/// Not allowed, or the server doesn't do quotes.
	case none
}

extension Status {
	/// For the post shown (the boosted one, for a boost).
	public var quotePermission: QuotePermission {
		switch displayed.quoteApproval?.currentUser {
		case "automatic": .automatic
		case "manual": .manual
		default: .none
		}
	}
}
