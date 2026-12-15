import Foundation
import MastodonAPI
import Observation

/// Writing a post or a reply.
@MainActor
@Observable
public final class ComposeModel {
	public enum Phase: Equatable {
		case editing
		case sending
		case failed(String)
		case sent(Status)
	}

	/// What the screen needs from outside, so tests can stand in.
	public struct Services: Sendable {
		public var publish: @Sendable (NewPost, String) async throws -> Status
		public var limits: @Sendable () async throws -> Instance

		public init(publish: @escaping @Sendable (NewPost, String) async throws -> Status, limits: @escaping @Sendable () async throws -> Instance) {
			self.publish = publish
			self.limits = limits
		}

		public static func live(_ client: MastodonClient) -> Services {
			Services(
				publish: { try await client.publish($0, idempotencyKey: $1) },
				limits: { try await client.instanceInfo() }
			)
		}
	}

	public var text: String
	public var hasContentWarning: Bool
	public var contentWarning: String
	public var visibility: Visibility
	/// ISO 639-1 code; nil lets the server use the account's default.
	public var language: String?
	public let replyTo: Status?
	public private(set) var phase = Phase.editing
	public private(set) var maxCharacters = 500
	private var charactersPerURL = 23

	@ObservationIgnored private let services: Services
	/// One per post, so sending again after a lost answer can't post twice.
	@ObservationIgnored private let idempotencyKey = UUID().uuidString

	/// - Parameters:
	///   - replyingTo: The post being answered, if any (a boost answers the
	///     post it shows).
	///   - ownAcct: Your own `acct`, left out of the mentions a reply starts with.
	public init(replyingTo: Status? = nil, ownAcct: String, services: Services) {
		let shown = replyingTo?.displayed
		self.replyTo = shown
		self.services = services
		if let shown {
			let people = [shown.account.acct] + shown.mentions.map(\.acct)
			var seen: Set<String> = [ownAcct.lowercased()]
			let mentions = people.filter { seen.insert($0.lowercased()).inserted }
			text = mentions.isEmpty ? "" : mentions.map { "@\($0)" }.joined(separator: " ") + " "
			contentWarning = shown.spoilerText
			hasContentWarning = !shown.spoilerText.isEmpty
			visibility = Self.moreRestricted(shown.visibility, than: .public)
			language = shown.language
		} else {
			text = ""
			contentWarning = ""
			hasContentWarning = false
			visibility = .public
			language = nil
		}
	}

	public convenience init(replyingTo: Status? = nil, ownAcct: String, client: MastodonClient) {
		self.init(replyingTo: replyingTo, ownAcct: ownAcct, services: .live(client))
	}

	/// "Reply to Alice" or "New post".
	public var title: String {
		guard let replyTo else { return "New post" }
		let name = replyTo.account.displayName.isEmpty ? replyTo.account.username : replyTo.account.displayName
		return "Reply to \(name)"
	}

	/// Characters left, counted as the server counts them: a link is always
	/// `charactersPerURL`, a mention counts without its server, and the
	/// content warning counts too.
	public var remaining: Int {
		maxCharacters - Self.length(of: text, urlLength: charactersPerURL) - (hasContentWarning ? contentWarning.count : 0)
	}

	/// "480 characters left." or "3 characters too many."
	public var remainingDescription: String {
		let left = remaining
		if left >= 0 {
			return left == 1 ? "1 character left." : "\(left.formatted()) characters left."
		}
		return -left == 1 ? "1 character too many." : "\((-left).formatted()) characters too many."
	}

	public var canSend: Bool {
		phase != .sending && remaining >= 0 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	/// The server's own limits; 500 and 23 until they arrive.
	public func loadLimits() async {
		guard let statuses = try? await services.limits().configuration?.statuses else { return }
		if let max = statuses.maxCharacters, max > 0 {
			maxCharacters = max
		}
		if let perURL = statuses.charactersReservedPerURL, perURL > 0 {
			charactersPerURL = perURL
		}
	}

	/// Publishes it. Returns the post on success; on failure `phase` says why.
	@discardableResult
	public func send() async -> Status? {
		guard canSend else { return nil }
		phase = .sending
		let post = NewPost(
			text: text,
			inReplyToID: replyTo?.id,
			visibility: visibility,
			spoilerText: hasContentWarning ? contentWarning : "",
			language: language
		)
		do {
			let status = try await services.publish(post, idempotencyKey)
			phase = .sent(status)
			return status
		} catch is CancellationError {
			phase = .editing
			return nil
		} catch {
			let reason = (error as? MastodonError)?.message ?? "Try again."
			phase = .failed("Couldn't send. \(reason)")
			return nil
		}
	}

	/// Spoken names for the choices, most public first.
	public static let visibilities: [(Visibility, String)] = [
		(.public, "Public"),
		(.unlisted, "Quiet public"),
		(.private, "Followers only"),
		(.direct, "Mentioned people only"),
	]

	static func moreRestricted(_ a: Visibility, than b: Visibility) -> Visibility {
		let order: [Visibility] = [.public, .unlisted, .private, .direct]
		let rank = { (visibility: Visibility) in order.firstIndex(of: visibility) ?? 0 }
		return rank(a) >= rank(b) ? a : b
	}

	/// Mastodon's count: links as `urlLength`, mentions without their server.
	static func length(of text: String, urlLength: Int) -> Int {
		var counted = text
		var links = 0
		if let url = try? Regex(#"https?://[^\s]+"#) {
			links = counted.matches(of: url).count
			counted = counted.replacing(url, with: "")
		}
		if let mention = try? Regex(#"(@[A-Za-z0-9_]+)@[A-Za-z0-9.\-]+[A-Za-z0-9]"#) {
			counted = counted.replacing(mention) { match in
				String(match.output[1].substring ?? "")
			}
		}
		return counted.count + links * urlLength
	}
}
