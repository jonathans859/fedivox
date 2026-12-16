import SwiftUI
import UIKit

/// One picture to show full screen.
struct ViewerImage: Hashable, Identifiable {
	let url: URL
	/// What VoiceOver reads for it: "Image: A cat on a sofa."
	let label: String
	var id: URL { url }
}

/// What the viewer opens with: the pictures, starting at one of them.
struct ViewerRequest: Identifiable {
	let id = UUID()
	let images: [ViewerImage]
	var start = 0
}

/// Pictures full screen, like the Photos app: pinch or double-tap to zoom,
/// swipe between them. For VoiceOver each picture is one element read by
/// its description; Done or the two-finger scrub closes it.
struct ImageViewer: View {
	let request: ViewerRequest
	@State private var index: Int
	@Environment(\.dismiss) private var dismiss

	init(request: ViewerRequest) {
		self.request = request
		_index = State(initialValue: min(max(request.start, 0), max(request.images.count - 1, 0)))
	}

	var body: some View {
		NavigationStack {
			Group {
				if request.images.count == 1, let only = request.images.first {
					ZoomableImage(image: only)
				} else {
					TabView(selection: $index) {
						ForEach(Array(request.images.enumerated()), id: \.offset) { offset, image in
							ZoomableImage(image: image)
								.tag(offset)
						}
					}
					.tabViewStyle(.page(indexDisplayMode: .automatic))
				}
			}
			.background(Color.black.ignoresSafeArea())
			.navigationTitle(title)
			.navigationBarTitleDisplayMode(.inline)
			.toolbarBackground(.visible, for: .navigationBar)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Done") { dismiss() }
				}
				if request.images.indices.contains(index) {
					ToolbarItem(placement: .primaryAction) {
						ShareLink(item: request.images[index].url) {
							Label("Share", systemImage: "square.and.arrow.up")
						}
					}
				}
			}
		}
		.accessibilityAction(.escape) { dismiss() }
	}

	private var title: String {
		request.images.count > 1 ? "Picture \((index + 1).formatted()) of \(request.images.count.formatted())" : "Picture"
	}
}

/// Loads one picture and shows it zoomable.
private struct ZoomableImage: View {
	let image: ViewerImage
	@State private var loaded: UIImage?
	@State private var failed = false

	var body: some View {
		Group {
			if let loaded {
				ZoomView(image: loaded, label: image.label)
			} else if failed {
				ContentUnavailableView {
					Label("Couldn't load the picture", systemImage: "photo")
				} description: {
					Text(image.label)
				}
			} else {
				ProgressView("Loading picture…")
					.tint(.white)
					.foregroundStyle(.white)
			}
		}
		.task(id: image.url) {
			do {
				let (data, _) = try await URLSession.shared.data(from: image.url)
				loaded = UIImage(data: data)
				failed = loaded == nil
			} catch is CancellationError {
				return
			} catch {
				failed = true
			}
		}
	}
}

private struct ZoomView: UIViewRepresentable {
	let image: UIImage
	let label: String

	func makeUIView(context: Context) -> ZoomScrollView {
		ZoomScrollView()
	}

	func updateUIView(_ view: ZoomScrollView, context: Context) {
		view.show(image, label: label)
	}
}

/// A scroll view that zooms its picture: pinch, or double-tap to zoom in
/// at that spot and again to zoom back out.
final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
	private let imageView = UIImageView()
	private var laidOutSize = CGSize.zero

	override init(frame: CGRect) {
		super.init(frame: frame)
		delegate = self
		minimumZoomScale = 1
		maximumZoomScale = 5
		showsVerticalScrollIndicator = false
		showsHorizontalScrollIndicator = false
		contentInsetAdjustmentBehavior = .never
		backgroundColor = .clear
		imageView.contentMode = .scaleAspectFit
		imageView.isUserInteractionEnabled = true
		imageView.isAccessibilityElement = true
		imageView.accessibilityTraits = .image
		imageView.accessibilityIgnoresInvertColors = true
		addSubview(imageView)
		let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
		doubleTap.numberOfTapsRequired = 2
		addGestureRecognizer(doubleTap)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("Not used from storyboards")
	}

	func show(_ image: UIImage, label: String) {
		if imageView.image !== image {
			imageView.image = image
			setZoomScale(1, animated: false)
			laidOutSize = .zero
			setNeedsLayout()
		}
		imageView.accessibilityLabel = label
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		// At full size the picture fills the view, letterboxed; resizing
		// (rotation) starts over from there.
		guard bounds.size != laidOutSize else { return }
		laidOutSize = bounds.size
		setZoomScale(1, animated: false)
		imageView.frame = bounds
		contentSize = bounds.size
	}

	func viewForZooming(in scrollView: UIScrollView) -> UIView? {
		imageView
	}

	@objc private func toggleZoom(_ recognizer: UITapGestureRecognizer) {
		if zoomScale > minimumZoomScale {
			setZoomScale(minimumZoomScale, animated: true)
		} else {
			let point = recognizer.location(in: imageView)
			let scale = min(maximumZoomScale, 2.5)
			let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
			zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
		}
	}
}
