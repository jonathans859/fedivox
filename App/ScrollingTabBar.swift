import SwiftUI

/// One tab in the bar.
struct TabBarItem: Equatable {
	let id: String
	let title: String
	let systemImage: String
	/// Shown on the icon and read as "3 new"; 0 for none.
	let badge: Int
}

/// A tab bar that scrolls sideways when its tabs don't fit. SwiftUI's own
/// puts every tab after the fifth under More on iPhone.
///
/// VoiceOver doesn't read a SwiftUI stack as a tab bar (`.isTabBar` has no
/// audible effect there), so each tab says it's a tab and where it is in
/// its value: "Selected, Home, tab, 1 of 7". A UIKit bar with the tab bar
/// trait was invisible to VoiceOver inside SwiftUI (build 56).
struct ScrollingTabBar: View {
	let items: [TabBarItem]
	let selection: String
	let select: (String) -> Void
	@State private var width: CGFloat = 0

	var body: some View {
		ScrollViewReader { proxy in
			ScrollView(.horizontal) {
				HStack(spacing: 0) {
					ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
						TabBarButton(
							item: item,
							position: index + 1,
							count: items.count,
							selected: item.id == selection
						) {
							select(item.id)
						}
						.id(item.id)
					}
				}
				// Tabs share the width when they fit, and scroll when not.
				.frame(minWidth: width)
			}
			.scrollIndicators(.hidden)
			.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
			.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
			.onChange(of: selection) {
				withAnimation { proxy.scrollTo(selection) }
			}
		}
		.background(Color(uiColor: .systemBackground))
		.overlay(alignment: .top) { Divider() }
		.accessibilityElement(children: .contain)
		.accessibilityAddTraits(.isTabBar)
	}
}

private struct TabBarButton: View {
	let item: TabBarItem
	let position: Int
	let count: Int
	let selected: Bool
	let action: () -> Void

	var body: some View {
		VStack(spacing: 2) {
			Image(systemName: item.systemImage)
				.symbolVariant(selected ? .fill : .none)
				.font(.title3)
				.overlay(alignment: .topTrailing) {
					if item.badge > 0 {
						Text(item.badge > 99 ? "99+" : item.badge.formatted())
							.font(.caption2.bold())
							.foregroundStyle(.white)
							.padding(.horizontal, 5)
							// #CC0000: white on it is 5.9:1; system red fails.
							.background(Capsule().fill(Color(red: 0.8, green: 0, blue: 0)))
							.offset(x: 12, y: -6)
					}
				}
			Text(item.title)
				.font(.caption)
				.fontWeight(selected ? .bold : .regular)
				.lineLimit(1)
		}
		.padding(.vertical, 6)
		.padding(.horizontal, 10)
		.frame(minWidth: 72, maxWidth: .infinity, minHeight: 44)
		.foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
		.contentShape(Rectangle())
		.onTapGesture(perform: action)
		// Past this size the bar would push the content off the screen;
		// long-pressing a tab shows it large, as in the system tab bar.
		.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
		.accessibilityShowsLargeContentViewer {
			Label(item.title, systemImage: item.systemImage)
		}
		// One element per tab, made here rather than from a Button: a
		// Button without its button trait fell apart into loose texts.
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(item.title)
		.accessibilityValue(spokenValue)
		.accessibilityAddTraits(selected ? .isSelected : [])
		.accessibilityAction { action() }
		.accessibilityRespondsToUserInteraction(true)
		.accessibilityIdentifier("tab:\(item.id)")
	}

	private var spokenValue: String {
		let place = "tab, \(position.formatted()) of \(count.formatted())"
		return item.badge > 0 ? "\(place), \(item.badge.formatted()) new" : place
	}
}
