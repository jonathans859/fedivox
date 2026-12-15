/// What can be done to someone's post with one request.
public enum StatusAction: String, Sendable, CaseIterable {
	case favourite, unfavourite
	case reblog, unreblog
	case bookmark, unbookmark
}
