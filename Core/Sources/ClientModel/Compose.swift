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
		/// Scheduled instead of sent, for this time.
		case scheduled(Date)
	}

	/// What the screen needs from outside, so tests can stand in.
	public struct Services: Sendable {
		public var publish: @Sendable (NewPost, String) async throws -> Status
		public var limits: @Sendable () async throws -> Instance
		/// Uploads a picture with its description; answers its media id.
		public var upload: @Sendable (FileUpload, String?) async throws -> String
		/// Changes an uploaded picture's description.
		public var describe: @Sendable (_ id: String, _ description: String) async throws -> Void
		/// People or hashtags matching what's being typed.
		public var suggest: @Sendable (ComposeToken.Kind, String) async throws -> [ComposeSuggestion]
		/// Publishes later; answers when.
		public var schedule: @Sendable (NewPost, Date, String) async throws -> Date

		public init(
			publish: @escaping @Sendable (NewPost, String) async throws -> Status,
			limits: @escaping @Sendable () async throws -> Instance,
			upload: @escaping @Sendable (FileUpload, String?) async throws -> String = { _, _ in throw MastodonError.offline },
			describe: @escaping @Sendable (_ id: String, _ description: String) async throws -> Void = { _, _ in throw MastodonError.offline },
			suggest: @escaping @Sendable (ComposeToken.Kind, String) async throws -> [ComposeSuggestion] = { _, _ in [] },
			schedule: @escaping @Sendable (NewPost, Date, String) async throws -> Date = { _, _, _ in throw MastodonError.offline }
		) {
			self.schedule = schedule
			self.publish = publish
			self.limits = limits
			self.upload = upload
			self.describe = describe
			self.suggest = suggest
		}

		public static func live(_ client: MastodonClient) -> Services {
			Services(
				publish: { try await client.publish($0, idempotencyKey: $1) },
				limits: { try await client.instanceInfo() },
				upload: { try await client.uploadMedia($0, description: $1).id },
				describe: { try await client.describeMedia(id: $0, description: $1) },
				suggest: { kind, query in
					switch kind {
					case .mention:
						try await client.searchAccounts(query, resolve: false, limit: 5).map { ComposeSuggestion(account: $0) }
					case .hashtag:
						try await client.search(query, kind: .hashtags, resolve: false, limit: 5).hashtags.map { ComposeSuggestion(tag: $0) }
					}
				},
				schedule: { try await client.schedule($0, at: $1, idempotencyKey: $2).scheduledAt }
			)
		}
	}

	/// A picture to post, with its description. Uploaded when the post is
	/// sent, so a post that's discarded leaves nothing behind.
	public struct Attachment: Identifiable, Sendable, Hashable {
		public let id: Int
		public var file: FileUpload
		public var description: String
		/// Set once uploaded, with the description it went up with.
		var uploaded: (id: String, description: String)?

		public static func == (a: Attachment, b: Attachment) -> Bool {
			a.id == b.id && a.file == b.file && a.description == b.description && a.uploaded?.id == b.uploaded?.id && a.uploaded?.description == b.uploaded?.description
		}

		public func hash(into hasher: inout Hasher) {
			hasher.combine(id)
		}
	}

	public var text: String
	public var hasContentWarning: Bool
	public var contentWarning: String
	public var visibility: Visibility
	/// ISO 639-1 code; nil lets the server use the account's default.
	public var language: String?
	/// When to publish it; nil for now.
	public var scheduledAt: Date?
	/// The clock, for checking the scheduled time; tests set their own.
	@ObservationIgnored public var now: @Sendable () -> Date = { Date() }
	public let replyTo: Status?
	/// The post being quoted, if any.
	public let quoting: Status?
	public private(set) var phase = Phase.editing
	public private(set) var maxCharacters = 500
	private var charactersPerURL = 23
	/// Pictures, in the order they're posted.
	public var attachments: [Attachment] = []
	public private(set) var maxAttachments = 4
	/// How long a picture's description may be.
	public private(set) var descriptionLimit = 1500
	/// A poll to post with it, or nil.
	public var poll: PollDraft?
	public private(set) var maxPollOptions = 4
	public private(set) var maxPollOptionCharacters = 50
	/// How long a poll can run, as the server allows.
	public private(set) var pollDurations = PollDraft.durations
	/// "Uploading picture 1 of 2." while sending.
	public private(set) var progress: String?
	private var nextAttachmentID = 0

	@ObservationIgnored private let services: Services
	/// One per post, so sending again after a lost answer can't post twice.
	@ObservationIgnored private let idempotencyKey = UUID().uuidString

	/// - Parameters:
	///   - replyingTo: The post being answered, if any (a boost answers the
	///     post it shows).
	///   - ownAcct: Your own `acct`, left out of the mentions a reply starts with.
	///   - quoting: The post being quoted, if any.
	public init(replyingTo: Status? = nil, quoting: Status? = nil, ownAcct: String, services: Services) {
		let shown = replyingTo?.displayed
		self.replyTo = shown
		self.quoting = quoting?.displayed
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

	public convenience init(replyingTo: Status? = nil, quoting: Status? = nil, ownAcct: String, client: MastodonClient) {
		self.init(replyingTo: replyingTo, quoting: quoting, ownAcct: ownAcct, services: .live(client))
	}

	/// "Reply to Alice", "Quote Alice" or "New post".
	public var title: String {
		if let replyTo {
			return "Reply to \(Self.name(of: replyTo))"
		}
		if let quoting {
			return "Quote \(Self.name(of: quoting))"
		}
		return "New post"
	}

	/// When the quoted post's author approves quotes first, says so.
	public var quoteNote: String? {
		guard let quoting, quoting.quotePermission == .manual else { return nil }
		return "\(Self.name(of: quoting)) approves quotes first. Yours shows once they do."
	}

	private static func name(of status: Status) -> String {
		status.account.displayName.isEmpty ? status.account.username : status.account.displayName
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
		phase != .sending && remaining >= 0 && invalidReason == nil
			&& (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
	}

	/// Why it can't be sent as it is, besides length, as a sentence.
	public var invalidReason: String? {
		if let scheduledAt, scheduledAt < now().addingTimeInterval(Self.minimumScheduleDelay) {
			return "Schedule it at least 5 minutes from now."
		}
		for (index, attachment) in attachments.enumerated() where attachment.description.count > descriptionLimit {
			return "The description of picture \(index + 1) is \((attachment.description.count - descriptionLimit).formatted()) characters too long."
		}
		if let poll {
			if !attachments.isEmpty {
				return "A post can't have both pictures and a poll."
			}
			let options = poll.options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			if options.contains(where: \.isEmpty) {
				return "Every poll option needs some text."
			}
			for (index, option) in options.enumerated() where option.count > maxPollOptionCharacters {
				return "Option \(index + 1) is \((option.count - maxPollOptionCharacters).formatted()) characters too long."
			}
			if Set(options.map { $0.lowercased() }).count < options.count {
				return "Two poll options are the same."
			}
		}
		return nil
	}

	public var canAddAttachment: Bool {
		attachments.count < maxAttachments && phase != .sending && poll == nil
	}

	/// How many more pictures fit.
	public var attachmentsLeft: Int {
		max(0, maxAttachments - attachments.count)
	}

	/// Adds a picture, if there's room.
	public func attach(_ file: FileUpload) {
		guard canAddAttachment else { return }
		attachments.append(Attachment(id: nextAttachmentID, file: file, description: ""))
		nextAttachmentID += 1
	}

	public func removeAttachment(_ id: Int) {
		attachments.removeAll { $0.id == id }
	}

	/// Moves a picture up (-1) or down (+1). Answers its new position,
	/// counted from 1, or nil when it can't move that way.
	@discardableResult
	public func moveAttachment(_ id: Int, by offset: Int) -> Int? {
		guard let index = attachments.firstIndex(where: { $0.id == id }), attachments.indices.contains(index + offset) else { return nil }
		attachments.swapAt(index, index + offset)
		return index + offset + 1
	}

	/// The server's own limits; 500, 23, 4 pictures and 1,500 characters of
	/// description until they arrive.
	public func loadLimits() async {
		guard let configuration = try? await services.limits().configuration else { return }
		if let statuses = configuration.statuses {
			if let max = statuses.maxCharacters, max > 0 {
				maxCharacters = max
			}
			if let perURL = statuses.charactersReservedPerURL, perURL > 0 {
				charactersPerURL = perURL
			}
			if let pictures = statuses.maxMediaAttachments, pictures > 0 {
				maxAttachments = pictures
			}
		}
		if let limit = configuration.mediaAttachments?.descriptionLimit, limit > 0 {
			descriptionLimit = limit
		}
		if let polls = configuration.polls {
			if let options = polls.maxOptions, options >= 2 {
				maxPollOptions = options
			}
			if let characters = polls.maxCharactersPerOption, characters > 0 {
				maxPollOptionCharacters = characters
			}
			let shortest = polls.minExpiration ?? 0
			let longest = polls.maxExpiration ?? Int.max
			let allowed = PollDraft.durations.filter { $0.seconds >= shortest && $0.seconds <= longest }
			if !allowed.isEmpty {
				pollDurations = allowed
			}
		}
	}

	// MARK: Poll

	public var canAddPoll: Bool {
		poll == nil && attachments.isEmpty && phase != .sending
	}

	/// Two empty options, open for a day (or the nearest the server allows).
	public func addPoll() {
		guard canAddPoll else { return }
		let day = pollDurations.first { $0.seconds >= 86_400 } ?? pollDurations.last ?? PollDraft.durations[5]
		poll = PollDraft(options: ["", ""], duration: day, multiple: false)
	}

	public var canAddPollOption: Bool {
		(poll?.options.count ?? maxPollOptions) < maxPollOptions
	}

	public func addPollOption() {
		guard canAddPollOption else { return }
		poll?.options.append("")
	}

	public func removePollOption(at index: Int) {
		guard let options = poll?.options, options.count > 2, options.indices.contains(index) else { return }
		poll?.options.remove(at: index)
	}

	/// Uploads what isn't uploaded yet, and descriptions changed since.
	/// Answers the media ids in order.
	private func uploadAttachments() async throws -> [String] {
		var ids: [String] = []
		for index in attachments.indices {
			let attachment = attachments[index]
			let description = attachment.description.trimmingCharacters(in: .whitespacesAndNewlines)
			if let uploaded = attachment.uploaded {
				if uploaded.description != description {
					try await services.describe(uploaded.id, description)
					attachments[index].uploaded = (uploaded.id, description)
				}
				ids.append(uploaded.id)
				continue
			}
			progress = attachments.count == 1 ? "Uploading the picture." : "Uploading picture \(index + 1) of \(attachments.count)."
			let id = try await services.upload(attachment.file, description.isEmpty ? nil : description)
			attachments[index].uploaded = (id, description)
			ids.append(id)
		}
		progress = nil
		return ids
	}

	// MARK: Suggestions

	/// People or hashtags for the @mention or #hashtag at the cursor.
	public private(set) var suggestions: [ComposeSuggestion] = []
	/// What the suggestions are for.
	public private(set) var suggestionToken: ComposeToken?
	/// How long typing has to pause before looking anything up.
	@ObservationIgnored var suggestionDelay: Duration = .milliseconds(300)
	@ObservationIgnored private var suggestionTask: Task<Void, Never>?

	/// Call when the text or the cursor (a character offset) changes.
	public func cursorMoved(to cursor: Int) {
		let token = ComposeToken.at(cursor, in: text)
		guard token?.kind != suggestionToken?.kind || token?.query != suggestionToken?.query else {
			suggestionToken = token
			return
		}
		suggestionToken = token
		suggestionTask?.cancel()
		guard let token else {
			suggestions = []
			return
		}
		let services = services
		let delay = suggestionDelay
		suggestionTask = Task { [weak self] in
			try? await Task.sleep(for: delay)
			guard !Task.isCancelled else { return }
			let found = (try? await services.suggest(token.kind, token.query)) ?? []
			guard !Task.isCancelled, let self, self.suggestionToken?.query == token.query else { return }
			self.suggestions = found
		}
	}

	/// Puts the suggestion in place of the word being typed, followed by a
	/// space. Answers where the cursor goes: right after it.
	@discardableResult
	public func accept(_ suggestion: ComposeSuggestion) -> Int? {
		guard let token = suggestionToken else { return nil }
		var characters = Array(text)
		guard token.end <= characters.count else { return nil }
		let spaceFollows = token.end < characters.count && characters[token.end].isWhitespace
		let inserted = Array(suggestion.insertion + (spaceFollows ? "" : " "))
		characters.replaceSubrange(token.start..<token.end, with: inserted)
		text = String(characters)
		suggestionTask?.cancel()
		suggestions = []
		suggestionToken = nil
		return token.start + suggestion.insertion.count + 1
	}

	/// Publishes it. Returns the post on success; on failure `phase` says why.
	@discardableResult
	public func send() async -> Status? {
		guard canSend else { return nil }
		phase = .sending
		defer { progress = nil }
		do {
			let mediaIDs = try await uploadAttachments()
			let post = NewPost(
				text: text,
				inReplyToID: replyTo?.id,
				visibility: visibility,
				spoilerText: hasContentWarning ? contentWarning : "",
				language: language,
				mediaIDs: mediaIDs,
				quotedStatusID: quoting?.id,
				poll: poll.map {
					NewPoll(
						options: $0.options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) },
						expiresIn: $0.duration.seconds,
						multiple: $0.multiple
					)
				}
			)
			if let scheduledAt {
				phase = .scheduled(try await services.schedule(post, scheduledAt, idempotencyKey))
				return nil
			}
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

	/// The server refuses times sooner than this.
	public static let minimumScheduleDelay: TimeInterval = 5 * 60

	/// The earliest time to offer, with a minute to spare for sending.
	public var earliestSchedule: Date {
		now().addingTimeInterval(Self.minimumScheduleDelay + 60)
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
