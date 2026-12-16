import Foundation

/// Talks to one Mastodon server, optionally as one signed-in account.
///
/// Every method throws `MastodonError`, or `CancellationError` when the calling
/// task is cancelled.
public struct MastodonClient: Sendable {
	/// The server's origin, for example `https://example.social`.
	public let instance: URL
	let accessToken: String?
	let userAgent: String?
	private let transport: any HTTPTransport

	public init(instance: URL, accessToken: String? = nil, userAgent: String? = nil, transport: any HTTPTransport) {
		self.instance = instance
		self.accessToken = accessToken
		self.userAgent = userAgent
		self.transport = transport
	}

	// MARK: Endpoints

	/// The signed-in account. Also the way to check a token still works.
	public func verifyCredentials() async throws -> Account {
		try await get("/api/v1/accounts/verify_credentials")
	}

	/// The server's name, version and limits. Works without a login.
	public func instanceInfo() async throws -> Instance {
		try await get("/api/v2/instance")
	}

	/// A page of the home timeline, newest first: the newest posts, those
	/// older than `maxID`, or those right after `minID` (the oldest of the
	/// newer ones). `limit` is capped at 40 by the server.
	public func homeTimeline(limit: Int? = nil, maxID: String? = nil, minID: String? = nil) async throws -> Page<Status> {
		var query = limitQuery(limit)
		if let maxID { query.append(URLQueryItem(name: "max_id", value: maxID)) }
		if let minID { query.append(URLQueryItem(name: "min_id", value: minID)) }
		return try await page(url(for: "/api/v1/timelines/home", query: query))
	}

	/// A page of notifications, newest first, paged like the home timeline.
	/// `types` keeps only those kinds (mentions only, say); empty means all.
	/// `limit` is capped at 80 by the server.
	public func notifications(limit: Int? = nil, maxID: String? = nil, minID: String? = nil, types: [MastodonNotification.Kind] = []) async throws -> Page<MastodonNotification> {
		var query = limitQuery(limit)
		if let maxID { query.append(URLQueryItem(name: "max_id", value: maxID)) }
		if let minID { query.append(URLQueryItem(name: "min_id", value: minID)) }
		query += types.map { URLQueryItem(name: "types[]", value: $0.rawValue) }
		return try await page(url(for: "/api/v1/notifications", query: query))
	}

	/// Votes in a poll: indexes into its options. Answers with the poll,
	/// results included.
	public func vote(inPoll id: String, choices: [Int]) async throws -> Poll {
		try await postForm("/api/v1/polls/\(Self.pathComponent(id))/votes", fields: choices.map { ("choices[]", String($0)) })
	}

	/// Private conversations, newest first. Pages only through the Link
	/// header: the ids behind it aren't post ids.
	public func conversations(limit: Int? = nil) async throws -> Page<Conversation> {
		try await page(url(for: "/api/v1/conversations", query: limitQuery(limit)))
	}

	/// Marks a conversation as read; answers with it.
	public func markConversationRead(id: String) async throws -> Conversation {
		try await postForm("/api/v1/conversations/\(Self.pathComponent(id))/read", fields: [])
	}

	/// One notification, for opening at the saved reading position.
	public func notification(id: String) async throws -> MastodonNotification {
		try await get("/api/v1/notifications/\(Self.pathComponent(id))")
	}

	/// How many notifications are newer than the notifications marker
	/// (Mastodon 4.3 and later; older servers answer 404).
	public func unreadNotificationCount() async throws -> Int {
		let unread: UnreadCount = try await get("/api/v1/notifications/unread_count")
		return unread.count
	}

	/// Lets someone who asked follow you.
	@discardableResult
	public func acceptFollowRequest(accountID: String) async throws -> Relationship {
		try await postForm("/api/v1/follow_requests/\(Self.pathComponent(accountID))/authorize", fields: [])
	}

	/// Turns down someone's request to follow you.
	@discardableResult
	public func declineFollowRequest(accountID: String) async throws -> Relationship {
		try await postForm("/api/v1/follow_requests/\(Self.pathComponent(accountID))/reject", fields: [])
	}

	/// A page of one of the other timelines, newest first. `maxID` and
	/// `minID` only work where `pagesByPostID`; the rest page through the
	/// Link header.
	public func statuses(from timeline: StatusTimeline, limit: Int? = nil, maxID: String? = nil, minID: String? = nil) async throws -> Page<Status> {
		var query = limitQuery(limit) + timeline.query
		if let maxID { query.append(URLQueryItem(name: "max_id", value: maxID)) }
		if let minID { query.append(URLQueryItem(name: "min_id", value: minID)) }
		return try await page(url(for: timeline.path, query: query))
	}

	/// The signed-in account's lists.
	public func lists() async throws -> [MastodonList] {
		try await get("/api/v1/lists")
	}

	/// The hashtags the signed-in account follows (the first page; up to 200).
	public func followedHashtags() async throws -> [Tag] {
		try await get("/api/v1/followed_tags", query: [URLQueryItem(name: "limit", value: "200")])
	}

	/// The saved reading positions, by timeline name. Timelines without one
	/// are missing from the answer.
	public func markers(_ timelines: [MarkerTimeline]) async throws -> [String: Marker] {
		try await get("/api/v1/markers", query: timelines.map { URLQueryItem(name: "timeline[]", value: $0.rawValue) })
	}

	/// Saves where reading stopped. Throws `.unexpectedStatus(409, …)` when
	/// another app saved at the same moment; the next save wins anyway.
	@discardableResult
	public func saveMarker(_ timeline: MarkerTimeline, lastReadID: String) async throws -> Marker? {
		let saved: [String: Marker] = try await postForm("/api/v1/markers", fields: [("\(timeline.rawValue)[last_read_id]", lastReadID)])
		return saved[timeline.rawValue]
	}

	public func status(id: String) async throws -> Status {
		try await get("/api/v1/statuses/\(Self.pathComponent(id))")
	}

	/// The posts above and below a post in its thread.
	public func context(ofStatus id: String) async throws -> StatusContext {
		try await get("/api/v1/statuses/\(Self.pathComponent(id))/context")
	}

	public func account(id: String) async throws -> Account {
		try await get("/api/v1/accounts/\(Self.pathComponent(id))")
	}

	/// A client for another server, without the login: the token never goes
	/// anywhere but its own server. Same transport and identification.
	public func anonymous(at server: URL) -> MastodonClient {
		MastodonClient(instance: server, accessToken: nil, userAgent: userAgent, transport: transport)
	}

	/// An account this server knows, by `alice` or `alice@other.example`.
	public func lookupAccount(acct: String) async throws -> Account {
		try await get("/api/v1/accounts/lookup", query: [URLQueryItem(name: "acct", value: acct)])
	}

	/// Searches for accounts. With `resolve`, the server fetches an account
	/// from another server it doesn't know yet (needs a login).
	public func searchAccounts(_ query: String, resolve: Bool, limit: Int = 5) async throws -> [Account] {
		let results: SearchResults = try await get("/api/v2/search", query: [
			URLQueryItem(name: "q", value: query),
			URLQueryItem(name: "type", value: "accounts"),
			URLQueryItem(name: "resolve", value: resolve ? "true" : "false"),
			URLQueryItem(name: "limit", value: String(limit)),
		])
		return results.accounts
	}

	/// Searches people, hashtags and posts, or one of them. With `resolve`,
	/// a full handle or a post's address is fetched from its server when
	/// yours doesn't know it yet. `offset` pages a single kind.
	public func search(_ query: String, kind: SearchKind? = nil, resolve: Bool = true, limit: Int = 20, offset: Int = 0) async throws -> SearchResults {
		var items = [
			URLQueryItem(name: "q", value: query),
			URLQueryItem(name: "resolve", value: resolve ? "true" : "false"),
			URLQueryItem(name: "limit", value: String(limit)),
		]
		if let kind { items.append(URLQueryItem(name: "type", value: kind.rawValue)) }
		if offset > 0 { items.append(URLQueryItem(name: "offset", value: String(offset))) }
		return try await get("/api/v2/search", query: items)
	}

	/// The hashtags someone features on their profile.
	public func featuredTags(accountID: String) async throws -> [FeaturedTag] {
		try await get("/api/v1/accounts/\(Self.pathComponent(accountID))/featured_tags")
	}

	/// A page of someone's posts and boosts, newest first, paged like the home
	/// timeline. Without replies unless asked, as on their profile page.
	/// `onlyMedia` keeps posts with pictures, video or audio.
	public func accountStatuses(
		id: String,
		limit: Int? = nil,
		maxID: String? = nil,
		minID: String? = nil,
		excludeReplies: Bool = true,
		excludeReblogs: Bool = false,
		onlyMedia: Bool = false
	) async throws -> Page<Status> {
		var query = limitQuery(limit)
		if let maxID { query.append(URLQueryItem(name: "max_id", value: maxID)) }
		if let minID { query.append(URLQueryItem(name: "min_id", value: minID)) }
		if excludeReplies { query.append(URLQueryItem(name: "exclude_replies", value: "true")) }
		if excludeReblogs { query.append(URLQueryItem(name: "exclude_reblogs", value: "true")) }
		if onlyMedia { query.append(URLQueryItem(name: "only_media", value: "true")) }
		return try await page(url(for: "/api/v1/accounts/\(Self.pathComponent(id))/statuses", query: query))
	}

	/// How the signed-in account and another one are connected. Nil when
	/// the server says nothing about it.
	public func relationship(accountID: String) async throws -> Relationship? {
		let found: [Relationship] = try await get("/api/v1/accounts/relationships", query: [URLQueryItem(name: "id[]", value: accountID)])
		return found.first { $0.id == accountID } ?? found.first
	}

	/// Follows an account, or changes how: with `reblogs` their boosts show
	/// in your home timeline, with `notify` you get a notification when they
	/// post. Left out, each stays as it is (on for a new follow's boosts).
	public func follow(accountID: String, reblogs: Bool? = nil, notify: Bool? = nil) async throws -> Relationship {
		var fields: [(String, String)] = []
		if let reblogs { fields.append(("reblogs", reblogs ? "true" : "false")) }
		if let notify { fields.append(("notify", notify ? "true" : "false")) }
		return try await postForm("/api/v1/accounts/\(Self.pathComponent(accountID))/follow", fields: fields)
	}

	/// Unfollows, mutes, blocks, or undoes it. Mutes include notifications.
	public func perform(_ action: AccountAction, accountID: String) async throws -> Relationship {
		try await postForm("/api/v1/accounts/\(Self.pathComponent(accountID))/\(action.rawValue)", fields: [])
	}

	/// Changes the signed-in account's profile. Answers with the account as
	/// it is now, `source` included.
	public func updateProfile(_ update: ProfileUpdate) async throws -> Account {
		let files = update.files
		if files.isEmpty {
			return try await postForm("/api/v1/accounts/update_credentials", fields: update.formFields, method: .patch)
		}
		return try await postMultipart("/api/v1/accounts/update_credentials", MultipartForm(fields: update.formFields, files: files), method: .patch)
	}

	/// Uploads a picture (or other media) for a post, with its description.
	/// Waits while the server is still processing it, since a post can't
	/// carry it before.
	public func uploadMedia(_ file: FileUpload, description: String?, pollInterval: Duration = .seconds(1), maxPolls: Int = 30) async throws -> MediaAttachment {
		var fields: [(String, String)] = []
		if let description, !description.isEmpty {
			fields.append(("description", description))
		}
		var attachment: MediaAttachment = try await postMultipart("/api/v2/media", MultipartForm(fields: fields, files: [(name: "file", file: file)]))
		var polls = 0
		while attachment.url == nil, polls < maxPolls {
			try await Task.sleep(for: pollInterval)
			attachment = try await get("/api/v1/media/\(Self.pathComponent(attachment.id))")
			polls += 1
		}
		return attachment
	}

	/// Changes an uploaded picture's description, before it's posted.
	@discardableResult
	public func describeMedia(id: String, description: String) async throws -> MediaAttachment {
		try await postForm("/api/v1/media/\(Self.pathComponent(id))", fields: [("description", description)], method: .put)
	}

	/// Who follows an account. Only the Link header pages this list: its ids
	/// aren't account ids. Empty when the account hides it.
	public func followers(accountID: String, limit: Int? = nil) async throws -> Page<Account> {
		try await page(url(for: "/api/v1/accounts/\(Self.pathComponent(accountID))/followers", query: limitQuery(limit)))
	}

	/// The people you muted, paged through the Link header.
	public func mutedAccounts(limit: Int? = nil) async throws -> Page<Account> {
		try await page(url(for: "/api/v1/mutes", query: limitQuery(limit)))
	}

	/// The people waiting for you to accept their follow, paged through
	/// the Link header.
	public func followRequests(limit: Int? = nil) async throws -> Page<Account> {
		try await page(url(for: "/api/v1/follow_requests", query: limitQuery(limit)))
	}

	/// The people you blocked, paged through the Link header.
	public func blockedAccounts(limit: Int? = nil) async throws -> Page<Account> {
		try await page(url(for: "/api/v1/blocks", query: limitQuery(limit)))
	}

	/// Follows a hashtag, so its posts reach Home.
	public func followHashtag(_ name: String) async throws -> Tag {
		try await postForm("/api/v1/tags/\(Self.pathComponent(name))/follow", fields: [])
	}

	public func unfollowHashtag(_ name: String) async throws -> Tag {
		try await postForm("/api/v1/tags/\(Self.pathComponent(name))/unfollow", fields: [])
	}

	/// Who an account follows, paged like `followers`.
	public func following(accountID: String, limit: Int? = nil) async throws -> Page<Account> {
		try await page(url(for: "/api/v1/accounts/\(Self.pathComponent(accountID))/following", query: limitQuery(limit)))
	}

	/// Who boosted a post. Only the Link header pages this list: its ids
	/// aren't account ids.
	public func rebloggedBy(statusID: String, limit: Int? = nil) async throws -> Page<Account> {
		try await page(url(for: "/api/v1/statuses/\(Self.pathComponent(statusID))/reblogged_by", query: limitQuery(limit)))
	}

	/// Who favourited a post, paged like `rebloggedBy`.
	public func favouritedBy(statusID: String, limit: Int? = nil) async throws -> Page<Account> {
		try await page(url(for: "/api/v1/statuses/\(Self.pathComponent(statusID))/favourited_by", query: limitQuery(limit)))
	}

	/// Favourites, boosts or bookmarks a post, or undoes it. Answers with the
	/// post as it is now. Boosting answers with the new boost, whose `reblog`
	/// is the post; `displayed` gives the post either way.
	public func perform(_ action: StatusAction, statusID: String) async throws -> Status {
		try await postForm("/api/v1/statuses/\(Self.pathComponent(statusID))/\(action.rawValue)", fields: [])
	}

	/// Publishes a post or a reply. The key makes a retry after a lost answer
	/// safe: the server publishes one post per key.
	public func publish(_ post: NewPost, idempotencyKey: String) async throws -> Status {
		try await postForm("/api/v1/statuses", fields: post.formFields, headers: ["Idempotency-Key": idempotencyKey])
	}

	/// Another page of any list, from a cursor of an earlier page.
	// MARK: Push

	/// This login's push subscription, or nil when it has none.
	public func pushSubscription() async throws -> PushSubscription? {
		do {
			return try await get("/api/v1/push/subscription")
		} catch MastodonError.notFound {
			return nil
		}
	}

	/// Subscribes this login to push, replacing any subscription it had.
	/// Needs the `push` scope.
	public func subscribePush(_ request: PushSubscriptionRequest) async throws -> PushSubscription {
		try await postForm("/api/v1/push/subscription", fields: request.formFields)
	}

	/// Changes what the subscription delivers, keeping its endpoint and keys.
	public func updatePush(alerts: Set<PushAlert>, policy: PushPolicy) async throws -> PushSubscription {
		try await postForm("/api/v1/push/subscription", fields: PushSubscriptionRequest.dataFields(alerts: alerts, policy: policy), method: .put)
	}

	/// Ends this login's push subscription.
	public func unsubscribePush() async throws {
		let _: EmptyResponse = try await postForm("/api/v1/push/subscription", fields: [], method: .delete)
	}

	public func page<Element: Decodable & Sendable>(_ cursor: PageCursor<Element>) async throws -> Page<Element> {
		try await page(cursor.url)
	}

	// MARK: Plumbing

	func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
		let response = try await send(HTTPRequest(url: url(for: path, query: query)))
		return try decode(T.self, from: response)
	}

	func postMultipart<T: Decodable>(_ path: String, _ form: MultipartForm, method: HTTPMethod = .post) async throws -> T {
		let request = HTTPRequest(
			method: method,
			url: url(for: path),
			headers: ["Content-Type": form.contentType],
			body: form.body
		)
		return try decode(T.self, from: await send(request))
	}

	func postForm<T: Decodable>(_ path: String, fields: [(String, String)], method: HTTPMethod = .post, headers: HTTPHeaders = [:]) async throws -> T {
		var headers = headers
		headers["Content-Type"] = "application/x-www-form-urlencoded"
		let request = HTTPRequest(
			method: method,
			url: url(for: path),
			headers: headers,
			body: FormBody.encode(fields)
		)
		return try decode(T.self, from: await send(request))
	}

	private func page<Element: Decodable & Sendable>(_ url: URL) async throws -> Page<Element> {
		let response = try await send(HTTPRequest(url: url))
		let list = try decode(LossyArray<Element>.self, from: response)
		let links = response.headers["Link"].map { LinkHeader.parse($0, relativeTo: url) } ?? [:]
		return Page(
			items: list.elements,
			next: cursor(links["next"]),
			previous: cursor(links["prev"]),
			unreadableCount: list.failures
		)
	}

	/// Sends a request with the login and identification headers, and turns
	/// every failure into a `MastodonError`.
	private func send(_ request: HTTPRequest) async throws -> HTTPResponse {
		var request = request
		request.headers["Accept"] = "application/json"
		if let accessToken {
			request.headers["Authorization"] = "Bearer \(accessToken)"
		}
		if let userAgent {
			request.headers["User-Agent"] = userAgent
		}
		let response: HTTPResponse
		do {
			response = try await transport.send(request)
		} catch let error as TransportError {
			throw MastodonError(error)
		}
		guard response.isSuccess else {
			throw MastodonError(response: response)
		}
		return response
	}

	private func decode<T: Decodable>(_ type: T.Type, from response: HTTPResponse) throws -> T {
		do {
			return try MastodonJSON.decoder().decode(type, from: response.body)
		} catch {
			throw MastodonError.invalidResponse(detail: "\(T.self): \(error)")
		}
	}

	/// Only links back to this server become cursors (see `PageCursor`).
	private func cursor<Element>(_ url: URL?) -> PageCursor<Element>? {
		guard let url, url.hasSameOrigin(as: instance) else {
			return nil
		}
		return PageCursor(url: url)
	}

	func url(for path: String, query: [URLQueryItem] = []) -> URL {
		var components = URLComponents()
		components.scheme = instance.scheme
		components.host = instance.host
		components.port = instance.port
		components.percentEncodedPath = path
		components.queryItems = query.isEmpty ? nil : query
		// Scheme and host come from a valid URL and the path is ours, so this
		// can't fail; fall back to the instance rather than force-unwrapping.
		return components.url ?? instance
	}

	private func limitQuery(_ limit: Int?) -> [URLQueryItem] {
		limit.map { [URLQueryItem(name: "limit", value: String($0))] } ?? []
	}

	/// Ids are numeric on Mastodon but opaque strings elsewhere; encode them so
	/// a stray `/` or `?` can't change the request.
	static func pathComponent(_ id: String) -> String {
		id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? id
	}
}
