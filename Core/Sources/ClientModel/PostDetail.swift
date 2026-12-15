import Foundation
import MastodonAPI
import Observation

/// Everything the post screen shows, as text ready to read. Built from a post
/// (or a boost of one) without the network, so it's tested like templates.
public struct PostDetail: Sendable, Hashable {
	/// "Alice Example, alice@example.social".
	public var author: String
	/// "Boosted by Bob.", "Replying to carol@example.social.": who else is
	/// involved, before the text.
	public var context: [String]
	/// The content warning, when there is one.
	public var contentWarning: String?
	/// Whether the text starts hidden behind the warning (the reader's
	/// setting decides).
	public var startsHidden: Bool
	/// The text, one entry per paragraph.
	public var paragraphs: [String]
	public var quote: QuotedPost?
	public var media: [Attachment]
	public var poll: PollResults?
	public var card: Card?
	/// Links, mentions and hashtags in the text, in reading order.
	public var links: [PostText.Link]
	/// When, who can see it, how many replies, boosts and favourites.
	public var facts: [String]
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
	}

	public struct PollResults: Sendable, Hashable {
		/// "Yes, 70%, your vote".
		public var options: [String]
		/// "Choose any. 10 people, ends in 23 hours."
		public var summary: String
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
		let name = SpokenText.name(shown.account.displayName, username: shown.account.username, emoji: settings.emojiInNames)
		author = name == shown.account.acct ? name : "\(name), \(shown.account.acct)"

		context = []
		if status.reblog != nil {
			let booster = SpokenText.name(status.account.displayName, username: status.account.username, emoji: settings.emojiInNames)
			context.append("Boosted by \(booster).")
		}
		if let accountID = shown.inReplyToAccountID {
			if accountID == shown.account.id {
				context.append("Replying to themselves.")
			} else if let mention = shown.mentions.first(where: { $0.id == accountID }) {
				context.append("Replying to \(mention.acct).")
			} else {
				context.append("A reply.")
			}
		}

		let warning = shown.spoilerText.trimmingCharacters(in: .whitespacesAndNewlines)
		contentWarning = warning.isEmpty ? nil : warning
		startsHidden = !warning.isEmpty && settings.contentWarnings == .warningOnly

		let showsQuote = shown.quote?.quotedStatus != nil
		let text = PostText(html: shown.content, mentions: shown.mentions, hidingQuoteFallback: showsQuote)
		paragraphs = text.text
			.components(separatedBy: "\n\n")
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
		links = text.links.filter { $0.url != nil }

		if let quote = shown.quote {
			if let quoted = quote.quotedStatus?.value {
				let quoteAuthor = SpokenText.name(quoted.account.displayName, username: quoted.account.username, emoji: settings.emojiInNames)
				let quoteText = PostText(html: quoted.content, mentions: quoted.mentions).text
				self.quote = QuotedPost(label: "Quoting \(quoteAuthor): \(quoteText)", status: quoted)
			} else {
				self.quote = QuotedPost(label: PostVariables.quoteStatus(quote.state), status: nil)
			}
		}

		media = shown.mediaAttachments.map { attachment in
			Attachment(id: attachment.id, label: PostVariables.media([attachment]), url: attachment.url ?? attachment.remoteURL)
		}

		if let poll = shown.poll {
			let own = Set(poll.ownVotes ?? [])
			let options = PostVariables.pollOptions(poll).enumerated().map { index, option in
				own.contains(index) ? "\(option), your vote" : option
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
		let counts = [
			PostVariables.countText(shown.repliesCount, "reply", "replies"),
			PostVariables.countText(shown.reblogsCount, "boost"),
			PostVariables.countText(shown.favouritesCount, "favourite"),
			PostVariables.countText(shown.quotesCount ?? 0, "quote"),
		].filter { !$0.isEmpty }
		if !counts.isEmpty {
			facts.append(Self.capitalisedSentence(counts.joined(separator: ", ")))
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

	/// The post as opened, a boost included.
	public let status: Status
	/// The posts it replies to, oldest first.
	public private(set) var ancestors: [Status] = []
	/// Replies to it and to those replies, in thread order.
	public private(set) var descendants: [Status] = []
	public private(set) var threadPhase: ThreadPhase
	/// When the labels were last worked out, for "4 minutes ago".
	public private(set) var now: Date

	private var threadLoaded = false
	private let loadContext: @Sendable (String) async throws -> StatusContext
	private let clock: @Sendable () -> Date

	public init(status: Status, loadContext: @escaping @Sendable (String) async throws -> StatusContext, clock: @escaping @Sendable () -> Date = { Date() }) {
		self.status = status
		self.loadContext = loadContext
		self.clock = clock
		now = clock()
		// A post that's no reply and has no replies has no thread to load.
		let shown = status.displayed
		threadPhase = shown.inReplyToID == nil && shown.repliesCount == 0 ? .loaded : .loading
	}

	public convenience init(status: Status, client: MastodonClient) {
		self.init(status: status, loadContext: { try await client.context(ofStatus: $0) })
	}

	public func detail(settings: TextSettings) -> PostDetail {
		PostDetail(status: status, in: TextEnvironment(settings: settings, now: now))
	}

	public func label(for status: Status, templates: PostTemplates, settings: TextSettings) -> String {
		templates.label(for: status, in: TextEnvironment(settings: settings, now: now))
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
