import ClientModel
import SwiftUI
import UIKit

/// Shows the open tab and keeps the others alive out of sight, as the
/// system tab bar does: each tab is its own hosting controller, and only
/// the open one is in the window. Tabs kept in a ZStack at zero opacity
/// stayed in the accessibility tree: the audit read their invisible text
/// and timed out on the rest.
///
/// A hosting controller doesn't inherit the SwiftUI environment, so
/// `content` must set everything the screens read.
struct TabContainer: UIViewControllerRepresentable {
	let tabs: [AppTab]
	let selection: String
	let content: (AppTab) -> AnyView

	func makeUIViewController(context: Context) -> TabContainerController {
		TabContainerController()
	}

	func updateUIViewController(_ controller: TabContainerController, context: Context) {
		controller.show(selection, tabs: tabs, content: content)
	}
}

final class TabContainerController: UIViewController {
	private var hosts: [String: UIHostingController<AnyView>] = [:]
	private var current: String?

	/// Built the first time a tab opens, then kept until it leaves the bar.
	func show(_ id: String, tabs: [AppTab], content: (AppTab) -> AnyView) {
		let ids = Set(tabs.map(\.id))
		for (key, host) in hosts where !ids.contains(key) {
			detach(host)
			hosts[key] = nil
			if current == key {
				current = nil
			}
		}
		for tab in tabs {
			hosts[tab.id]?.rootView = content(tab)
		}
		guard current != id, let tab = tabs.first(where: { $0.id == id }) else { return }
		if let old = current.flatMap({ hosts[$0] }) {
			detach(old)
		}
		let host = hosts[id] ?? UIHostingController(rootView: content(tab))
		hosts[id] = host
		addChild(host)
		host.view.frame = view.bounds
		host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		view.addSubview(host.view)
		host.didMove(toParent: self)
		current = id
	}

	private func detach(_ host: UIHostingController<AnyView>) {
		guard host.parent != nil else { return }
		host.willMove(toParent: nil)
		host.view.removeFromSuperview()
		host.removeFromParent()
	}
}
