import Foundation
import MastodonAPI

/// A post's HTML as plain text for VoiceOver, plus the links in it.
///
/// Paragraphs become blank lines and `<br>` a line break. Mastodon shortens long
/// links by hiding their start and end in `invisible` spans (so
/// `https://example.com/a/very/long/path` shows as `example.com/a/very/…`); the
/// hidden parts are dropped here too, or VoiceOver would read the whole URL.
public struct PostText: Sendable, Hashable {
	public let text: String
	/// In order of appearance. Each range points into `text`.
	public let links: [Link]

	public struct Link: Sendable, Hashable {
		public var kind: Kind
		/// The link as it reads in the text: `@alice`, `#swift`, `example.com/page`.
		public var title: String
		public var url: URL?
		public var range: Range<String.Index>
	}

	public enum Kind: Sendable, Hashable {
		/// `acct` is `alice` or `alice@other.example`, when the post's mention
		/// list says who it is.
		case mention(acct: String?)
		/// Without the `#`.
		case hashtag(name: String)
		case web
	}

	public static let empty = PostText(text: "", links: [])

	/// The text split at blank lines, each paragraph with its own links.
	public var paragraphs: [PostText] {
		var result: [PostText] = []
		var start = text.startIndex
		func add(_ range: Range<String.Index>) {
			let paragraph = String(text[range])
			let trimmed = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !trimmed.isEmpty else { return }
			let own = links.compactMap { link -> Link? in
				guard link.range.lowerBound >= range.lowerBound, link.range.upperBound <= range.upperBound else { return nil }
				let lower = paragraph.index(paragraph.startIndex, offsetBy: text.distance(from: range.lowerBound, to: link.range.lowerBound))
				let upper = paragraph.index(lower, offsetBy: text.distance(from: link.range.lowerBound, to: link.range.upperBound))
				var moved = link
				moved.range = lower..<upper
				return moved
			}
			result.append(PostText(text: paragraph, links: own))
		}
		while let gap = text.range(of: "\n\n", range: start..<text.endIndex) {
			add(start..<gap.lowerBound)
			start = gap.upperBound
		}
		add(start..<text.endIndex)
		return result
	}

	init(text: String, links: [Link]) {
		self.text = text
		self.links = links
	}

	/// - Parameters:
	///   - mentions: The post's mentions, to tell who a `@name` link is.
	///   - hidingQuoteFallback: Drop the `<p class="quote-inline">RE: link</p>`
	///     servers add for apps that can't show quotes. Pass `true` when the
	///     quoted post is shown separately.
	public init(html: String, mentions: [Mention] = [], hidingQuoteFallback: Bool = false) {
		var renderer = Renderer(mentions: mentions, hidingQuoteFallback: hidingQuoteFallback)
		for token in HTMLTokenizer(html) {
			renderer.handle(token)
		}
		self = renderer.finish()
	}
}

// MARK: - Rendering

private struct Renderer {
	let mentions: [Mention]
	let hidingQuoteFallback: Bool

	/// Built as Unicode scalars so link offsets stay exact while appending.
	private var output = String.UnicodeScalarView()
	private var pendingSpace = false
	/// Line breaks owed before the next visible text (2 = paragraph).
	private var pendingBreaks = 0
	private var hiddenDepth = 0
	private var preDepth = 0
	/// Tags whose end closes something we opened, innermost last.
	private var stack: [OpenTag] = []
	private var lists: [ListState] = []
	private var openLinks: [OpenLink] = []
	private var links: [(kind: PostText.Kind, url: URL?, start: Int, end: Int)] = []

	private enum OpenTag {
		case hidden, ellipsis, block, listItem, list, pre, link, other
	}

	private struct ListState {
		var ordered: Bool
		var counter = 0
	}

	private struct OpenLink {
		var classes: Set<String>
		var href: String?
		/// Set when the link's first character is written.
		var start: Int?
	}

	init(mentions: [Mention], hidingQuoteFallback: Bool) {
		self.mentions = mentions
		self.hidingQuoteFallback = hidingQuoteFallback
	}

	mutating func handle(_ token: HTMLToken) {
		switch token {
		case .text(let text):
			if hiddenDepth == 0 {
				appendText(text)
			}
		case .start(let name, let attributes, let selfClosing):
			start(name, attributes: attributes, selfClosing: selfClosing)
		case .end(let name):
			end(name)
		}
	}

	private mutating func start(_ name: String, attributes: [String: String], selfClosing: Bool) {
		let classes = Set((attributes["class"] ?? "").split(separator: " ").map(String.init))
		if name == "br" {
			if hiddenDepth == 0 {
				requestBreaks(1, force: true)
			}
			return
		}
		if selfClosing || Self.voidElements.contains(name) {
			return
		}
		if hiddenDepth > 0 || classes.contains("invisible") || Self.skippedElements.contains(name)
			|| (name == "p" && classes.contains("quote-inline") && hidingQuoteFallback) {
			hiddenDepth += 1
			stack.append(.hidden)
			return
		}
		switch name {
		case "p", "div", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6":
			requestBreaks(2)
			stack.append(.block)
		case "pre":
			requestBreaks(2)
			preDepth += 1
			stack.append(.pre)
		case "ul", "ol":
			requestBreaks(lists.isEmpty ? 2 : 1)
			lists.append(ListState(ordered: name == "ol"))
			stack.append(.list)
		case "li":
			requestBreaks(1)
			let marker: String
			if lists.isEmpty {
				marker = "• "
			} else {
				lists[lists.count - 1].counter += 1
				let list = lists[lists.count - 1]
				marker = list.ordered ? "\(list.counter). " : "• "
			}
			appendRaw(marker)
			stack.append(.listItem)
		case "a":
			openLinks.append(OpenLink(classes: classes, href: attributes["href"], start: nil))
			stack.append(.link)
		case "span" where classes.contains("ellipsis"):
			stack.append(.ellipsis)
		default:
			stack.append(.other)
		}
	}

	private mutating func end(_ name: String) {
		guard !Self.voidElements.contains(name), let tag = stack.popLast() else {
			return
		}
		switch tag {
		case .hidden:
			hiddenDepth -= 1
		case .block, .listItem:
			requestBreaks(tag == .block ? 2 : 1)
		case .pre:
			preDepth -= 1
			requestBreaks(2)
		case .list:
			lists.removeLast()
			requestBreaks(lists.isEmpty ? 2 : 1)
		case .ellipsis:
			appendText("…")
		case .link:
			if let link = openLinks.popLast() {
				closeLink(link)
			}
		case .other:
			break
		}
	}

	/// Called right before visible characters are written.
	private mutating func markLinkStarts() {
		for index in openLinks.indices where openLinks[index].start == nil {
			openLinks[index].start = output.count
		}
	}

	private mutating func closeLink(_ link: OpenLink) {
		guard let start = link.start, output.count > start else { return }
		removeScheme(from: start)
		let end = output.count
		guard end > start else { return }
		let title = String(String.UnicodeScalarView(output[output.index(output.startIndex, offsetBy: start)..<output.endIndex]))
		let url = link.href.flatMap(URL.init(string:))
		let kind: PostText.Kind
		if link.classes.contains("hashtag") || (link.classes.contains("mention") && title.hasPrefix("#")) {
			kind = .hashtag(name: String(title.drop { $0 == "#" }))
		} else if link.classes.contains("mention") || link.classes.contains("u-url") {
			let match = mentions.first { $0.url != nil && $0.url == url }
			kind = .mention(acct: match?.acct ?? (title.hasPrefix("@") ? String(title.dropFirst()) : nil))
		} else {
			kind = .web
		}
		links.append((kind, url, start, end))
	}

	/// Some server software writes the whole URL as a link's text. Drop the
	/// scheme, as Mastodon's own shortened links do, so VoiceOver doesn't read
	/// "https colon slash slash". The link was the last thing written, so it
	/// runs from `start` to the end of the output.
	private mutating func removeScheme(from start: Int) {
		let linkStart = output.index(output.startIndex, offsetBy: start)
		let text = String(String.UnicodeScalarView(output[linkStart...]))
		for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) && text.count > scheme.count {
			let schemeEnd = output.index(linkStart, offsetBy: scheme.unicodeScalars.count)
			output.removeSubrange(linkStart..<schemeEnd)
			return
		}
	}

	private mutating func requestBreaks(_ count: Int, force: Bool = false) {
		if force {
			// <br> always adds a line, even right after another one.
			if !output.isEmpty || pendingBreaks > 0 {
				pendingBreaks += count
			}
		} else {
			pendingBreaks = max(pendingBreaks, count)
		}
		pendingSpace = false
	}

	private mutating func appendText(_ text: String) {
		if preDepth > 0 {
			guard !text.isEmpty else { return }
			flushPending()
			markLinkStarts()
			output.append(contentsOf: text.unicodeScalars)
			return
		}
		for scalar in text.unicodeScalars {
			if scalar.properties.isWhitespace {
				pendingSpace = true
			} else {
				flushPending()
				markLinkStarts()
				output.append(scalar)
			}
		}
	}

	/// Text written by us (list markers): no whitespace collapsing.
	private mutating func appendRaw(_ text: String) {
		flushPending()
		markLinkStarts()
		output.append(contentsOf: text.unicodeScalars)
	}

	private mutating func flushPending() {
		if !output.isEmpty {
			if pendingBreaks > 0 {
				// Trailing spaces before a break are never wanted.
				while let last = output.last, last == " " {
					output.removeLast()
				}
				output.append(contentsOf: String(repeating: "\n", count: min(pendingBreaks, 2)).unicodeScalars)
			} else if pendingSpace, let last = output.last, last != "\n" {
				output.append(" ")
			}
		}
		pendingBreaks = 0
		pendingSpace = false
	}

	func finish() -> PostText {
		let text = String(output)
		var result: [PostText.Link] = []
		for link in links {
			let scalars = text.unicodeScalars
			let lower = scalars.index(scalars.startIndex, offsetBy: link.start)
			let upper = scalars.index(scalars.startIndex, offsetBy: link.end)
			let range = lower..<upper
			result.append(PostText.Link(kind: link.kind, title: String(text[range]), url: link.url, range: range))
		}
		return PostText(text: text, links: result)
	}

	private static let voidElements: Set<String> = ["br", "img", "hr", "wbr", "input", "meta", "link", "source"]
	private static let skippedElements: Set<String> = ["script", "style", "template"]
}
