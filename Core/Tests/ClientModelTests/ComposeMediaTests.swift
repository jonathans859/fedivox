import Foundation
import MastodonAPI
import TestFixtures
import Testing
@testable import ClientModel

private final class Log: @unchecked Sendable {
	private let lock = NSLock()
	private(set) var entries: [String] = []
	private(set) var posts: [NewPost] = []
	func add(_ entry: String) { lock.withLock { entries.append(entry) } }
	func add(_ post: NewPost) { lock.withLock { posts.append(post) } }
}

@MainActor
@Suite struct ComposeMediaTests {
	private let picture = FileUpload(data: Data([0xFF, 0xD8, 0xFF]), filename: "picture.jpg", mimeType: "image/jpeg")

	private func model(log: Log, failPublishOnce: Bool = false) throws -> ComposeModel {
		let posted = try MastodonJSON.decoder().decode(Status.self, from: TestFixtures.data("live-status"))
		let failures = Log()
		return ComposeModel(ownAcct: "me", services: ComposeModel.Services(
			publish: { post, _ in
				log.add(post)
				if failPublishOnce && failures.entries.isEmpty {
					failures.add("failed")
					throw MastodonError.offline
				}
				return posted
			},
			limits: { throw MastodonError.offline },
			upload: { file, description in
				log.add("upload \(file.filename) \(description ?? "-")")
				return "m\(log.entries.count)"
			},
			describe: { id, description in log.add("describe \(id) \(description)") }
		))
	}

	@Test func picturesAloneCanBePosted() async throws {
		let log = Log()
		let model = try model(log: log)
		#expect(!model.canSend)
		model.attach(picture)
		#expect(model.canSend)
		model.attachments[0].description = " A cat on a mat. "
		#expect(await model.send() != nil)
		#expect(log.entries == ["upload picture.jpg A cat on a mat."])
		#expect(log.posts.first?.mediaIDs == ["m1"])
	}

	@Test func aRetryUploadsNothingTwiceButSendsANewDescription() async throws {
		let log = Log()
		let model = try model(log: log, failPublishOnce: true)
		model.text = "Look"
		model.attach(picture)
		model.attach(picture)
		#expect(await model.send() == nil)
		model.attachments[1].description = "Second"
		#expect(await model.send() != nil)
		#expect(log.entries == ["upload picture.jpg -", "upload picture.jpg -", "describe m2 Second"])
		#expect(log.posts.map(\.mediaIDs) == [["m1", "m2"], ["m1", "m2"]])
	}

	@Test func noMoreThanTheServerTakes() throws {
		let model = try model(log: Log())
		for _ in 0..<6 { model.attach(picture) }
		#expect(model.attachments.count == 4)
		#expect(!model.canAddAttachment)
		#expect(model.attachmentsLeft == 0)
	}

	@Test func picturesMoveAndGo() throws {
		let model = try model(log: Log())
		model.attach(picture)
		model.attach(picture)
		let second = model.attachments[1].id
		#expect(model.moveAttachment(second, by: -1) == 1)
		#expect(model.moveAttachment(second, by: -1) == nil)
		model.removeAttachment(second)
		#expect(model.attachments.count == 1)
	}

	@Test func aTooLongDescriptionStopsSending() throws {
		let model = try model(log: Log())
		model.attach(picture)
		model.attachments[0].description = String(repeating: "a", count: 1502)
		#expect(model.invalidReason == "The description of picture 1 is 2 characters too long.")
		#expect(!model.canSend)
	}
}
