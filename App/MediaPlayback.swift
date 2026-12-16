import AVFoundation
import AVKit
import UIKit

/// Plays a post's video, GIF or audio in the system player, presented
/// full screen over the app. The player's own controls, Done button and
/// the escape gesture work with VoiceOver. GIFs loop, as on the web.
/// Hold it while it plays: it puts the audio session back when closed.
@MainActor
final class MediaPlayback: NSObject, @MainActor AVPlayerViewControllerDelegate {
	private let player: AVQueuePlayer
	private var looper: AVPlayerLooper?
	private let previousCategory: AVAudioSession.Category
	private let previousOptions: AVAudioSession.CategoryOptions
	private var finished = false

	init(url: URL, loops: Bool) {
		let item = AVPlayerItem(url: url)
		player = AVQueuePlayer()
		let session = AVAudioSession.sharedInstance()
		previousCategory = session.category
		previousOptions = session.categoryOptions
		super.init()
		if loops {
			looper = AVPlayerLooper(player: player, templateItem: item)
		} else {
			player.insert(item, after: nil)
		}
	}

	/// Presents the player over whatever is showing.
	func present() {
		let session = AVAudioSession.sharedInstance()
		// Plays with the silent switch on, and pauses other audio.
		try? session.setCategory(.playback, mode: .moviePlayback)
		try? session.setActive(true)
		let controller = AVPlayerViewController()
		controller.player = player
		controller.delegate = self
		controller.allowsPictureInPicturePlayback = false
		guard let top = Self.topController() else {
			finish()
			return
		}
		top.present(controller, animated: true) { [player] in
			player.play()
		}
	}

	func playerViewController(_ playerViewController: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator) {
		coordinator.animate(alongsideTransition: nil) { [weak self] context in
			guard !context.isCancelled else { return }
			self?.finish()
		}
	}

	/// Stops and gives the audio back to whatever was playing before.
	func finish() {
		guard !finished else { return }
		finished = true
		player.pause()
		looper?.disableLooping()
		let session = AVAudioSession.sharedInstance()
		try? session.setActive(false, options: .notifyOthersOnDeactivation)
		try? session.setCategory(previousCategory, options: previousOptions)
	}

	private static func topController() -> UIViewController? {
		let scene = UIApplication.shared.connectedScenes
			.compactMap { $0 as? UIWindowScene }
			.first { $0.activationState == .foregroundActive }
		var top = scene?.keyWindow?.rootViewController
		while let presented = top?.presentedViewController {
			top = presented
		}
		return top
	}
}
