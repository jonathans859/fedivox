import Foundation
import Testing
@testable import WebPush

@Suite struct RelayedPushTests {
	@Test func readsWhatTheRelaySends() throws {
		let push = try #require(RelayedPush(userInfo: [
			"aps": ["alert": ["title": "New notification"]],
			"p": Data("ciphertext".utf8).base64EncodedString(),
			"e": "aesgcm",
			"k": "BNcRdreALRFX",
			"s": "lngarbyKfMoi9Z75xYXmkg",
			"x": "acct-1",
		]))
		#expect(push.body == Data("ciphertext".utf8))
		#expect(push.encoding == "aesgcm")
		#expect(push.salt?.count == 16)
		#expect(push.serverKey != nil)
		#expect(push.subscriptionID == "acct-1")
	}

	@Test func needsABodyAndAnEncoding() {
		#expect(RelayedPush(userInfo: ["e": "aes128gcm"]) == nil)
		#expect(RelayedPush(userInfo: ["p": "AAAA"]) == nil)
	}

	@Test func readsMastodonsPayload() throws {
		let json = #"{"access_token":"secret","preferred_locale":"en","notification_id":123,"notification_type":"favourite","icon":"https://example.com/a.png","title":"Amet favourited your post","body":"Hello"}"#
		let push = try MastodonPush.decode(Data(json.utf8))
		#expect(push.notificationID == "123")
		#expect(push.notificationType == "favourite")
		#expect(push.title == "Amet favourited your post")
		#expect(push.body == "Hello")
		#expect(push.category == nil)
	}

	@Test func mentionsFollowsAndRequestsGetActions() throws {
		func category(_ type: String) throws -> String? {
			try MastodonPush.decode(Data(#"{"notification_id":"1","notification_type":"\#(type)","title":"t","body":"b"}"#.utf8)).category
		}
		#expect(try category("mention") == MastodonPush.Category.post)
		#expect(try category("status") == MastodonPush.Category.post)
		#expect(try category("follow") == MastodonPush.Category.follow)
		#expect(try category("follow_request") == MastodonPush.Category.followRequest)
		#expect(try category("reblog") == nil)
	}
}

#if canImport(CryptoKit) || canImport(Crypto)

/// The receiver's keys from RFC 8291's example (section 5).
private func exampleKeys() throws -> WebPushKeys {
	try WebPushKeys(
		privateKey: try #require(RelayedPush.base64URL("q1dXpw3UpT5VOmu_cf_v6ih07Aems3njxI-JWgLcM94")),
		authSecret: try #require(RelayedPush.base64URL("BTBZMqHH6r4Tts7J_aSIgg"))
	)
}

@Suite struct WebPushDecryptionTests {
	@Test func publicKeyMatchesTheRFCExample() throws {
		let expected = RelayedPush.base64URL("BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4")
		#expect(try exampleKeys().publicKey == expected)
	}

	@Test func decryptsRFC8291sExample() throws {
		let body = try #require(RelayedPush.base64URL(
			"DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
		))
		let plaintext = try WebPushDecryption.decrypt(body, encoding: "aes128gcm", keys: try exampleKeys())
		#expect(String(decoding: plaintext, as: UTF8.self) == "When I grow up, I want to be a watermelon")
	}

	/// Made with the http_ece reference library (version "aesgcm") from the
	/// same receiver keys, RFC 8291's sender key, and this salt.
	@Test func decryptsTheOlderAesgcmDraft() throws {
		let body = try #require(RelayedPush.base64URL(
			"LmPE90xnC7eG4vrc_85qtadv5J12OGoAzVoil9NkSaG7nlejRa7V-nW3lhpL4csYLjkdVMsspwBGE24ap7TwDnXs9ax1Kg"
		))
		let plaintext = try WebPushDecryption.decrypt(
			body,
			encoding: "aesgcm",
			serverKey: RelayedPush.base64URL("BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8"),
			salt: RelayedPush.base64URL("lngarbyKfMoi9Z75xYXmkg"),
			keys: try exampleKeys()
		)
		#expect(String(decoding: plaintext, as: UTF8.self) == #"{"title":"Amet favourited your post","body":"Hello"}"#)
	}

	@Test func otherKeysCantDecrypt() throws {
		let body = try #require(RelayedPush.base64URL(
			"DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
		))
		#expect(throws: WebPushError.decryptionFailed) {
			try WebPushDecryption.decrypt(body, encoding: "aes128gcm", keys: WebPushKeys.generate())
		}
	}

	@Test func refusesUnknownEncodings() throws {
		#expect(throws: WebPushError.unsupportedEncoding("gzip")) {
			try WebPushDecryption.decrypt(Data([1, 2, 3]), encoding: "gzip", keys: try exampleKeys())
		}
	}

	@Test func generatedKeysAreUsable() throws {
		let keys = WebPushKeys.generate()
		#expect(keys.publicKey.count == 65)
		#expect(keys.authSecret.count == 16)
		let roundTrip = try JSONDecoder().decode(WebPushKeys.self, from: JSONEncoder().encode(keys))
		#expect(roundTrip == keys)
	}
}

#endif

@Suite struct PushSoundTests {
	@Test func eachKindHasItsOwnDefault() {
		let choices = PushSoundChoices()
		let sounds = ["mention", "favourite", "reblog", "follow"].map { choices.sound(for: $0).id }
		#expect(Set(sounds).count == sounds.count)
		#expect(choices.sound(for: "admin.sign_up") == .system)
	}

	@Test func aChoiceWinsAndSurvivesSaving() throws {
		var choices = PushSoundChoices()
		choices.set(.silent, for: "favourite")
		let decoded = try JSONDecoder().decode(PushSoundChoices.self, from: JSONEncoder().encode(choices))
		#expect(decoded.sound(for: "favourite") == .silent)
		#expect(decoded.sound(for: "favourite").fileName == nil)
	}

	@Test func aRemovedSoundFallsBackToTheDefault() {
		let choices = PushSoundChoices(byKind: ["mention": "glass", "admin.report": "gone"])
		#expect(choices.sound(for: "mention").id == PushSoundChoices.defaults["mention"])
		#expect(choices.sound(for: "admin.report") == .system)
	}

	@Test func everyDefaultIsABundledSound() {
		for id in PushSoundChoices.defaults.values {
			#expect(PushSound.bundled.contains { $0.id == id }, "\(id)")
		}
	}
}
