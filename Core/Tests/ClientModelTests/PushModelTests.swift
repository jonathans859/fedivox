import Foundation
import MastodonAPI
import Testing
@testable import ClientModel

/// A server and a device in memory.
private final class FakePush: @unchecked Sendable {
	var subscription: PushSubscription?
	var requests: [PushSubscriptionRequest] = []
	var keys: Set<String> = []
	var token = "aabb"
	var denied = false
	var failNextSubscribe = false

	let endpoint = PushEndpoint(relay: URL(string: "https://push.example")!, topic: "com.example.app", production: true)

	var services: PushModel.Services {
		PushModel.Services(
			current: { self.subscription },
			subscribe: { request in
				if self.failNextSubscribe {
					self.failNextSubscribe = false
					throw MastodonError.forbidden(serverMessage: nil)
				}
				self.requests.append(request)
				let made = PushSubscription(id: "1", endpoint: request.endpoint, alerts: request.alerts, policy: request.policy, standard: true)
				self.subscription = made
				return made
			},
			update: { alerts, policy in
				let changed = PushSubscription(id: "1", endpoint: self.subscription!.endpoint, alerts: alerts, policy: policy, standard: true)
				self.subscription = changed
				return changed
			},
			unsubscribe: { self.subscription = nil },
			deviceToken: {
				if self.denied { throw PushPermissionDenied() }
				return self.token
			},
			makeKeys: { id in
				self.keys.insert(id)
				return (Data(repeating: 4, count: 65), Data(repeating: 1, count: 16))
			},
			removeKeys: { self.keys.remove($0) },
			hasKeys: { self.keys.contains($0) }
		)
	}
}

@MainActor
@Suite struct PushModelTests {
	@Test func offUntilTurnedOn() async throws {
		let fake = FakePush()
		let model = PushModel(endpoint: fake.endpoint, services: fake.services)
		await model.load()
		#expect(model.phase == .off)

		await model.setOn(true)
		#expect(model.phase == .on)
		let request = try #require(fake.requests.first)
		#expect(request.alerts == PushModel.defaultAlerts)
		#expect(request.endpoint.absoluteString.hasPrefix("https://push.example/relay-to/com.example.app/production/aabb/"))
		let id = try #require(fake.endpoint.subscriptionID(in: request.endpoint))
		#expect(fake.keys == [id])
	}

	@Test func turningOffRemovesTheKeys() async {
		let fake = FakePush()
		let model = PushModel(endpoint: fake.endpoint, services: fake.services)
		await model.setOn(true)
		await model.setOn(false)
		#expect(model.phase == .off)
		#expect(fake.subscription == nil)
		#expect(fake.keys.isEmpty)
	}

	@Test func aDeniedPermissionSaysWhere() async {
		let fake = FakePush()
		fake.denied = true
		let model = PushModel(endpoint: fake.endpoint, services: fake.services)
		await model.load()
		await model.setOn(true)
		#expect(model.phase == .off)
		#expect(model.problem?.contains("Settings app") == true)
		#expect(model.permissionDenied)
	}

	@Test func aRefusedSubscriptionLeavesNoKeys() async {
		let fake = FakePush()
		fake.failNextSubscribe = true
		let model = PushModel(endpoint: fake.endpoint, services: fake.services)
		await model.load()
		await model.setOn(true)
		#expect(model.phase == .off)
		#expect(fake.keys.isEmpty)
		#expect(model.problem?.contains("Sign out") == true)
	}

	@Test func changesGoToTheServer() async {
		let fake = FakePush()
		let model = PushModel(endpoint: fake.endpoint, services: fake.services)
		await model.setOn(true)
		await model.setAlert(.favourite, on: false)
		await model.setPolicy(.followed)
		#expect(fake.subscription?.alerts.contains(.favourite) == false)
		#expect(fake.subscription?.policy == .followed)
		#expect(model.policy == .followed)
	}

	@Test func aNewDeviceTokenSubscribesAgain() async throws {
		let fake = FakePush()
		await PushModel(endpoint: fake.endpoint, services: fake.services).setOn(true)
		let first = try #require(fake.requests.first?.endpoint)
		fake.token = "ccdd"

		let model = PushModel(endpoint: fake.endpoint, services: fake.services)
		await model.load()
		#expect(model.phase == .on)
		#expect(fake.requests.count == 2)
		#expect(fake.subscription?.endpoint.absoluteString.contains("/ccdd/") == true)
		// The old keys are gone, the new ones kept.
		#expect(fake.keys.count == 1)
		#expect(!fake.keys.contains(fake.endpoint.subscriptionID(in: first) ?? ""))
	}

	@Test func anUnchangedSubscriptionIsLeftAlone() async {
		let fake = FakePush()
		await PushModel(endpoint: fake.endpoint, services: fake.services).setOn(true)
		let model = PushModel(endpoint: fake.endpoint, services: fake.services)
		await model.load()
		#expect(fake.requests.count == 1)
		#expect(model.phase == .on)
	}

	@Test func missingKeysSubscribeAgain() async {
		let fake = FakePush()
		await PushModel(endpoint: fake.endpoint, services: fake.services).setOn(true)
		fake.keys.removeAll()
		await PushModel(endpoint: fake.endpoint, services: fake.services).load()
		#expect(fake.requests.count == 2)
		#expect(fake.keys.count == 1)
	}

	@Test func endpointsCarryTheSubscriptionID() {
		let endpoint = PushEndpoint(relay: URL(string: "https://push.example")!, topic: "com.example.app", production: false)
		let url = endpoint.url(deviceToken: "ff00", subscriptionID: "0123abcd")
		#expect(url.absoluteString == "https://push.example/relay-to/com.example.app/development/ff00/0123abcd")
		#expect(endpoint.subscriptionID(in: url) == "0123abcd")
		#expect(endpoint.subscriptionID(in: URL(string: "https://other.example/relay-to/com.example.app/x/y/z")!) == nil)
		#expect(PushEndpoint.newSubscriptionID().count == 16)
	}
}
