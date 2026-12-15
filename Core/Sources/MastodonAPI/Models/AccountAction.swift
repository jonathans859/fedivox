/// What can be done to another account besides following it.
public enum AccountAction: String, Sendable, Hashable, CaseIterable {
	/// Also withdraws a follow request.
	case unfollow
	case mute
	case unmute
	case block
	case unblock
}
