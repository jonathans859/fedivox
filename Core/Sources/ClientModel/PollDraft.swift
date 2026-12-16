import Foundation

/// A poll being written.
public struct PollDraft: Equatable, Sendable {
	public var options: [String]
	public var duration: Duration
	/// Whether people can choose more than one option.
	public var multiple: Bool

	public init(options: [String], duration: Duration, multiple: Bool) {
		self.options = options
		self.duration = duration
		self.multiple = multiple
	}

	/// How long a poll runs, with its spoken name.
	public struct Duration: Hashable, Sendable, Identifiable {
		public var seconds: Int
		public var name: String
		public var id: Int { seconds }
	}

	/// The choices offered, shortest first, before the server's limits.
	public static let durations: [Duration] = [
		Duration(seconds: 300, name: "5 minutes"),
		Duration(seconds: 1_800, name: "30 minutes"),
		Duration(seconds: 3_600, name: "1 hour"),
		Duration(seconds: 21_600, name: "6 hours"),
		Duration(seconds: 43_200, name: "12 hours"),
		Duration(seconds: 86_400, name: "1 day"),
		Duration(seconds: 259_200, name: "3 days"),
		Duration(seconds: 604_800, name: "7 days"),
	]
}
