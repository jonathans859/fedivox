import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

@MainActor
struct MessageRequestsTests {
	private let server = URL(string: "https://example.social")!
	private let policyJSON = """
	{"for_not_following":"accept","for_not_followers":"accept","for_new_accounts":"filter","for_private_mentions":"filter","for_limited_accounts":"filter","for_bots":"accept","summary":{"pending_requests_count":1,"pending_notifications_count":2}}
	"""

	private func requestJSON() throws -> String {
		let status = try JSONSerialization.jsonObject(with: TestFixtures.data("status")) as? [String: Any] ?? [:]
		let request: [String: Any] = ["id": "7", "created_at": "2026-12-16T08:00:00.000Z", "updated_at": "2026-12-16T08:00:00.000Z", "account": status["account"] ?? [:], "notifications_count": "2", "last_status": status]
		return String(decoding: try JSONSerialization.data(withJSONObject: [request]), as: UTF8.self)
	}

	@Test func loadsAcceptsAndChangesThePolicy() async throws {
		let transport = FakeTransport()
		await transport.respond(to: .get, "/api/v1/notifications/requests", json: try requestJSON())
		await transport.respond(to: .get, "/api/v2/notifications/policy", json: policyJSON)
		await transport.respond(to: .post, "/api/v1/notifications/requests/7/accept", json: "{}")
		await transport.respond(to: .patch, "/api/v2/notifications/policy", json: policyJSON.replacingOccurrences(of: #""for_not_following":"accept""#, with: #""for_not_following":"filter""#))
		let model = MessageRequests(client: MastodonClient(instance: server, transport: transport))
		await model.load()
		let request = try #require(model.requests.first)
		#expect(request.notificationsCount == 2)
		#expect(model.policy?.summary?.pendingRequestsCount == 1)
		#expect(model.policy?[.newAccounts] == .filter)
		let summary = MessageRequests.summary(of: request) { _ in "Hello" }
		#expect(summary.hasSuffix("2 notifications. Latest: Hello"))
		#expect(await model.accept(request).hasPrefix("Accepted."))
		#expect(model.requests.isEmpty)
		#expect(await model.set(.notFollowing, to: .filter) == nil)
		#expect(String(decoding: await transport.requests.last?.body ?? Data(), as: UTF8.self) == "for_not_following=filter")
		#expect(model.policy?[.notFollowing] == .filter)
	}
}
