import SwiftUI
import UIKit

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
/// Built in UIKit because VoiceOver reads elements as tabs ("tab, 2 of 7")
/// only inside a container with the tab bar trait, which SwiftUI can't
/// build (`.isTabBar` on a SwiftUI stack doesn't do it).
struct ScrollingTabBar: UIViewRepresentable {
	let items: [TabBarItem]
	let selection: String
	let select: @MainActor (String) -> Void

	func makeUIView(context: Context) -> TabBarView {
		TabBarView()
	}

	func updateUIView(_ view: TabBarView, context: Context) {
		view.select = select
		view.update(items: items, selection: selection)
	}

	func sizeThatFits(_ proposal: ProposedViewSize, uiView: TabBarView, context: Context) -> CGSize? {
		let height = uiView.barHeight
		guard let width = proposal.width, width.isFinite else {
			return CGSize(width: uiView.naturalWidth, height: height)
		}
		return CGSize(width: width, height: height)
	}
}

final class TabBarView: UIView {
	var select: (@MainActor (String) -> Void)?
	private let scrollView = UIScrollView()
	private let separator = UIView()
	private var buttons: [TabButton] = []
	private var selection = ""
	private var scrollToSelection = true

	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = .systemBackground
		separator.backgroundColor = .separator
		scrollView.showsHorizontalScrollIndicator = false
		scrollView.scrollsToTop = false
		addSubview(scrollView)
		addSubview(separator)
		isAccessibilityElement = false
		accessibilityTraits = .tabBar
		// Long-press a tab to see it large, as in the system tab bar, for
		// text sizes the bar doesn't grow to.
		addInteraction(UILargeContentViewerInteraction())
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: TabBarView, _: UITraitCollection) in
			view.restyle()
		}
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) is not used")
	}

	/// The title font: grows with the text size up to Extra Extra Extra
	/// Large; past that the large content viewer takes over, as in the
	/// system tab bar.
	private var titleFont: UIFont {
		let category = traitCollection.preferredContentSizeCategory
		let capped = category > .extraExtraExtraLarge ? UIContentSizeCategory.extraExtraExtraLarge : category
		return UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: UITraitCollection(preferredContentSizeCategory: capped))
	}

	var barHeight: CGFloat {
		TabButton.height(for: titleFont)
	}

	var naturalWidth: CGFloat {
		buttons.reduce(0) { $0 + $1.naturalWidth }
	}

	func update(items: [TabBarItem], selection: String) {
		if selection != self.selection {
			scrollToSelection = true
		}
		self.selection = selection
		while buttons.count < items.count {
			let button = TabButton()
			button.onSelect = { [weak self] id in self?.select?(id) }
			scrollView.addSubview(button)
			buttons.append(button)
		}
		while buttons.count > items.count {
			buttons.removeLast().removeFromSuperview()
		}
		let font = titleFont
		for (button, item) in zip(buttons, items) {
			button.configure(item, selected: item.id == selection, font: font)
		}
		accessibilityElements = buttons
		setNeedsLayout()
	}

	private func restyle() {
		let font = titleFont
		for button in buttons {
			button.restyle(font: font)
		}
		invalidateIntrinsicContentSize()
		setNeedsLayout()
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		separator.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 1 / max(traitCollection.displayScale, 1))
		scrollView.frame = bounds
		let widths = buttons.map(\.naturalWidth)
		let widest = widths.max() ?? 0
		// Equal widths when they fit, like the system bar; otherwise each
		// tab as wide as it needs, and the bar scrolls.
		let fits = widest * CGFloat(buttons.count) <= bounds.width
		var x: CGFloat = 0
		for (button, width) in zip(buttons, widths) {
			let width = fits ? bounds.width / CGFloat(max(buttons.count, 1)) : width
			button.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
			x += width
		}
		scrollView.contentSize = CGSize(width: x, height: bounds.height)
		if scrollToSelection, let selected = buttons.first(where: \.isSelected) {
			scrollToSelection = false
			scrollView.scrollRectToVisible(selected.frame.insetBy(dx: -selected.frame.width / 2, dy: 0), animated: window != nil)
		}
	}
}

private final class TabButton: UIControl {
	var onSelect: (@MainActor (String) -> Void)?
	private var id = ""
	private var systemImage = ""
	private let icon = UIImageView()
	private let title = UILabel()
	private let badge = UILabel()

	private static let padding: CGFloat = 6
	private static let minimumWidth: CGFloat = 72

	static func height(for font: UIFont) -> CGFloat {
		padding + iconSize(for: font) + 2 + font.lineHeight.rounded(.up) + padding
	}

	private static func iconSize(for font: UIFont) -> CGFloat {
		(font.pointSize * 2).rounded()
	}

	override init(frame: CGRect) {
		super.init(frame: frame)
		icon.contentMode = .center
		title.textAlignment = .center
		title.lineBreakMode = .byTruncatingTail
		badge.textAlignment = .center
		badge.textColor = .white
		badge.backgroundColor = .systemRed
		badge.layer.masksToBounds = true
		for view in [icon, title, badge] {
			view.isUserInteractionEnabled = false
			addSubview(view)
		}
		isAccessibilityElement = true
		showsLargeContentViewer = true
		scalesLargeContentImage = true
		addAction(UIAction { [weak self] _ in self?.choose() }, for: .touchUpInside)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) is not used")
	}

	func configure(_ item: TabBarItem, selected: Bool, font: UIFont) {
		id = item.id
		systemImage = item.systemImage
		isSelected = selected
		title.text = item.title
		badge.text = item.badge > 99 ? "99+" : item.badge.formatted()
		badge.isHidden = item.badge == 0
		accessibilityLabel = item.title
		accessibilityIdentifier = "tab:\(item.id)"
		accessibilityValue = item.badge == 0 ? nil : "\(item.badge.formatted()) new"
		accessibilityTraits = selected ? [.button, .selected] : .button
		largeContentTitle = item.title
		restyle(font: font)
	}

	func restyle(font: UIFont) {
		let color: UIColor = isSelected ? tintColor : .label
		title.font = isSelected ? UIFont(descriptor: font.fontDescriptor.withSymbolicTraits(.traitBold) ?? font.fontDescriptor, size: font.pointSize) : font
		title.textColor = color
		icon.tintColor = color
		let configuration = UIImage.SymbolConfiguration(pointSize: Self.iconSize(for: font) * 0.8)
		let name = isSelected ? "\(systemImage).fill" : systemImage
		let image = UIImage(systemName: name, withConfiguration: configuration) ?? UIImage(systemName: systemImage, withConfiguration: configuration)
		icon.image = image
		largeContentImage = UIImage(systemName: systemImage)
		badge.font = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: traitCollection).withSize(font.pointSize * 0.85)
		setNeedsLayout()
	}

	var naturalWidth: CGFloat {
		max(Self.minimumWidth, title.intrinsicContentSize.width + 24)
	}

	override func tintColorDidChange() {
		super.tintColorDidChange()
		if let font = title.font {
			restyle(font: font)
		}
	}

	override var isHighlighted: Bool {
		didSet { alpha = isHighlighted ? 0.5 : 1 }
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		let font = title.font ?? .preferredFont(forTextStyle: .caption1)
		let iconSize = Self.iconSize(for: font)
		icon.frame = CGRect(x: 0, y: Self.padding, width: bounds.width, height: iconSize)
		let titleHeight = font.lineHeight.rounded(.up)
		title.frame = CGRect(x: 4, y: Self.padding + iconSize + 2, width: bounds.width - 8, height: titleHeight)
		let badgeSize = badge.intrinsicContentSize
		let badgeHeight = max(badgeSize.height + 2, 16)
		let badgeWidth = max(badgeSize.width + 8, badgeHeight)
		badge.frame = CGRect(x: bounds.midX + iconSize * 0.25, y: Self.padding - 2, width: badgeWidth, height: badgeHeight)
		badge.layer.cornerRadius = badgeHeight / 2
	}

	private func choose() {
		onSelect?(id)
	}

	override func accessibilityActivate() -> Bool {
		choose()
		return true
	}
}
