import Foundation
import MastodonAPI
import Observation

/// Everything the post screen shows, as text ready to read. Built from a post
/// (or a boost of one) without the network, so it's tested like templates.
public struct PostDetail: Sendable, Hashable {
	/// "Alice Example, alice@example.social".
	public var author: String
	/// Opens with the author's name.
	public var authorAccount: Account
	/// The name alone, for showing beside the picture.
	public var authorName: String
	/// "@alice@example.social".
	public var authorHandle: String
	public var authorInitial: String
	/// "Boosted by Bob.", for a boost.
	public var booster: String?
	public var boosterAccount: Account?
	/// "Replying to carol@example.social.", for a reply.
	public var replyTo: String?
	/// Who the post mentions, to open a mention's profile.
	public var mentions: [Mention]
	/// The content warning, when there is one.
	public var contentWarning: String?
	/// Whether the text starts hidden behind the warning (the reader's
	/// setting decides).
	public var startsHidden: Bool
	/// The text, one entry per paragraph, each with its links.
	public var paragraphs: [PostText]
	public var quote: QuotedPost?
	public var media: [Attachment]
	public var poll: PollResults?
	public var card: Card?
	/// When it was posted and edited, and who can see it.
	public var facts: [String]
	/// "2 replies", "No replies".
	public var replies: String
	/// "5 boosts", "No boosts"; the list of who boosted opens from it.
	public var boosts: Reaction
	public var favourites: Reaction
	/// "1 quote", or nothing when there are none.
	public var quotes: String?
	/// The post's page on its own server.
	public var url: URL?

	public struct QuotedPost: Sendable, Hashable {
		/// "Quoting Alice: the text", or why the quote can't be shown.
		public var label: String
		/// The quoted post, to open, when it can be shown.
		public var status: Status?
	}

	public struct Attachment: Sendable, Hashable, Identifiable {
		public var id: String
		/// "Image: A cat on a sofa.", "Video, 1 minute 3 seconds, no description."
		public var label: String
		public var url: URL?
		/// A small picture of it: the image itself, or a video's still.
		public var preview: URL?
		/// Whether it plays (video, GIF, audio), for a play symbol.
		public var plays: Bool
		/// A GIF, which plays over and over without sound.
		public var loops: Bool = false
	}

	public struct PollResults: Sendable, Hashable {
		public var options: [Option]
		/// "Choose any. 10 people, ends in 23 hours."
		public var summary: String
	}

	public struct Option: Sendable, Hashable {
		/// "Yes, 70%, your vote".
		public var text: String
		public var title: String
		/// The share of the votes, 0 to 1, when results are visible.
		public var share: Double?
		public var isOwnVote: Bool
	}

	public struct Reaction: Sendable, Hashable {
		public var text: String
		public var count: Int
	}

	public struct Card: Sendable, Hashable {
		/// "Timeline tour, Video Example".
		public var title: String
		public var description: String
		public var url: URL?
	}

	public init(status: Status, in environment: TextEnvironment) {
		let shown = status.displayed
		let settings = environment.settings
		let name = SpokenText.name(of: shown.account, settings: settings)
		author = name == shown.account.acct ? name : "\(name), \(shown.account.acct)"
		authorAccount = shown.account
		authorName = name
		authorHandle = "@" + shown.account.acct
		authorInitial = name.first.map { String($0).uppercased() } ?? "?"
		mentions = shown.mentions

		if status.reblog != nil {
			let boosterName = SpokenText.name(of: status.account, settings: settings)
			booster = "Boosted by \(boosterName)."
			boosterAccount = status.account
		}
		if let accountID = shown.inReplyToAccountID {
			if accountID == shown.account.id {
				replyTo = "Replying to themselves."
			} else if let mention = shown.mentions.first(where: { $0.id == accountID }) {
				replyTo = "Replying to \(mention.acct)."
			} else {
				replyTo = "A reply."
			}
		}

		let warning = shown.spoilerText.trimmingCharacters(in: .whitespacesAndNewlines)
		contentWarning = warning.isEmpty ? nil : warning
		startsHidden = !warning.isEmpty && settings.contentWarnings == .warningOnly

		let showsQuote = shown.quote?.quotedStatus != nil
		let text = PostText(html: shown.content, mentions: shown.mentions, hidingQuoteFallback: showsQuote)
		paragraphs = text.paragraphs

		if let quote = shown.quote {
			if let quoted = quote.quotedStatus?.value {
				let quoteAuthor = SpokenText.name(of: quoted.account, settings: settings)
				let quoteText = PostText(html: quoted.content, mentions: quoted.mentions).text
				self.quote = QuotedPost(label: "Quoting \(quoteAuthor): \(quoteText)", status: quoted)
			} else {
				self.quote = QuotedPost(label: PostVariables.quoteStatus(quote.state), status: nil)
			}
		}

		media = shown.mediaAttachments.map { attachment in
			Attachment(
				id: attachment.id,
				label: PostVariables.media([attachment]),
				url: attachment.url ?? attachment.remoteURL,
				preview: attachment.previewURL,
				plays: attachment.type != .image,
				loops: attachment.type == .gifv
			)
		}

		if let poll = shown.poll {
			let own = Set(poll.ownVotes ?? [])
			let total = poll.multiple ? (poll.votersCount ?? poll.votesCount) : poll.votesCount
			let options = PostVariables.pollOptions(poll).enumerated().map { index, option in
				let votes = poll.options[index].votesCount
				return Option(
					text: own.contains(index) ? "\(option), your vote" : option,
					title: poll.options[index].title,
					share: votes.map { total > 0 ? Double($0) / Double(total) : 0 },
					isOwnVote: own.contains(index)
				)
			}
			let state = PostVariables.pollState(poll, in: environment)
			self.poll = PollResults(options: options, summary: (poll.multiple ? "Choose any. " : "") + Self.capitalisedSentence(state))
		}

		if let card = shown.card {
			let title = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
			let site = card.providerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			if !title.isEmpty {
				self.card = Card(
					title: site.isEmpty ? title : "\(title), \(site)",
					description: card.description.trimmingCharacters(in: .whitespacesAndNewlines),
					url: card.url
				)
			}
		}

		facts = ["Posted \(SpokenText.absoluteTime(shown.createdAt, in: environment))."]
		if let edited = shown.editedAt {
			facts.append("Edited \(SpokenText.absoluteTime(edited, in: environment)).")
		}
		let visibility = PostVariables.visibility(shown.visibility)
		facts.append(visibility.isEmpty ? "Public." : Self.capitalisedSentence(visibility))
		replies = shown.repliesCount > 0 ? SpokenText.count(shown.repliesCount, "reply", "replies") : "No replies"
		boosts = Reaction(text: shown.reblogsCount > 0 ? SpokenText.count(shown.reblogsCount, "boost") : "No boosts", count: shown.reblogsCount)
		favourites = Reaction(text: shown.favouritesCount > 0 ? SpokenText.count(shown.favouritesCount, "favourite") : "No favourites", count: shown.favouritesCount)
		if let count = shown.quotesCount, count > 0 {
			quotes = SpokenText.count(count, "quote")
		}
		url = shown.url ?? URL(string: shown.uri)
	}

	/// "unlisted" → "Unlisted."
	private static func capitalisedSentence(_ text: String) -> String {
		SpokenText.sentence(text.prefix(1).uppercased() + text.dropFirst())
	}
}

/// The post screen: the post itself, and the thread around it once loaded.
@MainActor
@Observable
public final class PostDetailModel {
	public enum ThreadPhase: Equatable, Sendable {
		case loading
		case loaded
		/// The message is a sentence.
		case failed(String)
	}

	/// The post as opened, a boost included, refreshed with the thread so
	/// the counts are current.
	public private(set) var status: Status
	/// The posts it replies to, oldest first.
	public private(set) var ancestors: [Status] = []
	/// Replies to it and to those replies, in thread order.
	public private(set) var descendants: [Status] = []
	public private(set) var threadPhase: ThreadPhase
	/// True when the server says the post no longer exists.
	public private(set) var isDeleted = false
	/// When the labels were last worked out, for "4 minutes ago".
	public private(set) var now: Date

	private var threadLoaded = false
	private let loadContext: @Sendable (String) async throws -> StatusContext
	private let loadStatus: @Sendable (String) async throws -> Status
	private let loadOriginal: (@Sendable () async throws -> Status)?
	private let castVote: (@Sendable (_ pollID: String, _ choices: [Int]) async throws -> Poll)?
	private let clock: @Sendable () -> Date
	/// The texts rendered for the thread's rows, kept between redraws.
	private let labels = RenderMemo<Status, String>()
	private let summaries = RenderMemo<Status, PostSummary>()

	/// - Parameter loadOriginal: Reads the post from its own server, which
	///   knows every reply, boost and favourite; yours only knows those it saw.
	public init(
		status: Status,
		loadContext: @escaping @Sendable (String) async throws -> StatusContext,
		loadStatus: @escaping @Sendable (String) async throws -> Status,
		loadOriginal: (@Sendable () async throws -> Status)? = nil,
		vote: (@Sendable (_ pollID: String, _ choices: [Int]) async throws -> Poll)? = nil,
		clock: @escaping @Sendable () -> Date = { Date() }
	) {
		self.status = status
		self.loadContext = loadContext
		self.loadStatus = loadStatus
		self.loadOriginal = loadOriginal
		self.castVote = vote
		self.clock = clock
		now = clock()
		// A post that's no reply and has no replies has no thread to load.
		let shown = status.displayed
		threadPhase = shown.inReplyToID == nil && shown.repliesCount == 0 ? .loaded : .loading
	}

	public convenience init(status: Status, client: MastodonClient) {
		var loadOriginal: (@Sendable () async throws -> Status)?
		if let origin = OriginPost(uri: status.displayed.uri, localServer: client.instance) {
			let remote = client.anonymous(at: origin.server)
			loadOriginal = { try await remote.status(id: origin.id) }
		}
		self.init(
			status: status,
			loadContext: { try await client.context(ofStatus: $0) },
			loadStatus: { try await client.status(id: $0) },
			loadOriginal: loadOriginal,
			vote: { try await client.vote(inPoll: $0, choices: $1) }
		)
	}

	/// Whether you can still vote in the post's poll.
	public var canVote: Bool {
		guard castVote != nil, let poll = status.displayed.poll else { return false }
		return !poll.expired && poll.voted != true && (poll.expiresAt.map { $0 > clock() } ?? true)
	}

	/// Votes in the post's poll. Answers why it failed, as a sentence, or
	/// nil when the vote is in and the results are showing.
	public func vote(_ choices: [Int]) async -> String? {
		guard let castVote, let poll = status.displayed.poll, !choices.isEmpty else {
			return "Choose an option first."
		}
		do {
			let updated = try await castVote(poll.id, choices)
			if let boosted = status.reblog?.value {
				var post = boosted
				post.poll = updated
				status.reblog = Indirect(post)
			} else {
				status.poll = updated
			}
			now = clock()
			return nil
		} catch let error as MastodonError {
			return "Your vote didn't count. \(error.message)"
		} catch {
			return "Your vote didn't count. Try again."
		}
	}

	/// "2 replies", or "2 replies and 3 replies to them" when the thread goes
	/// deeper, so the heading matches the posts listed under it.
	public var repliesHeading: String {
		let id = status.displayed.id
		let direct = descendants.filter { $0.inReplyToID == id }.count
		let deeper = descendants.count - direct
		let first = SpokenText.count(direct, "reply", "replies")
		guard deeper > 0 else { return first }
		return "\(first) and \(SpokenText.count(deeper, "reply to them", "replies to them"))"
	}

	/// Fetches the post again for current counts. A failure keeps what's
	/// shown: the post itself is already on screen.
	public func refresh() async {
		async let original = try? loadOriginal?()
		var fresh = status.displayed
		do {
			fresh = try await loadStatus(status.displayed.id)
		} catch MastodonError.notFound {
			isDeleted = true
			_ = await original
			return
		} catch {
			// Offline or similar: what's on screen stays.
		}
		if let original = await original {
			fresh.repliesCount = original.repliesCount
			fresh.reblogsCount = original.reblogsCount
			fresh.favouritesCount = original.favouritesCount
			fresh.quotesCount = original.quotesCount ?? fresh.quotesCount
		}
		if let boosted = status.reblog?.value, boosted.id == fresh.id {
			status.reblog = Indirect(fresh)
		} else {
			status = fresh
		}
		now = clock()
	}

	public func detail(settings: TextSettings) -> PostDetail {
		PostDetail(status: status, in: TextEnvironment(settings: settings, now: now))
	}

	/// The detail with your favourites, boosts and bookmarks applied.
	public func detail(settings: TextSettings, interactions: Interactions?) -> PostDetail {
		PostDetail(status: interactions?.applied(to: status) ?? status, in: TextEnvironment(settings: settings, now: now))
	}

	public func label(for status: Status, templates: PostTemplates, settings: TextSettings) -> String {
		let context = RenderContext(settings: settings, now: now, templates: templates)
		return labels.value(for: status, id: status.id, in: context) {
			templates.label(for: status, in: context.environment)
		}
	}

	public func summary(for status: Status, settings: TextSettings) -> PostSummary {
		let context = RenderContext(settings: settings, now: now)
		return summaries.value(for: status, id: status.id, in: context) {
			PostSummary(status: status, in: context.environment)
		}
	}

	/// Loads the thread, unless it's loaded already or there is none.
	public func loadThread() async {
		guard needsThread, !threadLoaded else { return }
		threadPhase = .loading
		do {
			let context = try await loadContext(status.displayed.id)
			ancestors = context.ancestors
			descendants = context.descendants
			now = clock()
			threadLoaded = true
			threadPhase = .loaded
		} catch {
			threadPhase = .failed(TimelineModel.message(for: error, loading: "the thread"))
		}
	}

	private var needsThread: Bool {
		let shown = status.displayed
		return shown.inReplyToID != nil || shown.repliesCount > 0
	}
}
