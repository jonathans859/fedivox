import AudioToolbox
import ClientModel
import SwiftUI

/// What the app plays and taps for the person's own actions and for live
/// posts: always extra to what VoiceOver says, never the only sign. The
/// vibration follows the system haptics setting; the sounds follow the
/// In-app sounds setting and the silent switch.
@MainActor
final class Feedback {
	enum Sound: String, CaseIterable {
		case newPosts = "come-here"
		case sent = "worked-out"
		case done = "involved"
		case failed = "something-you-dont-mess-with"
	}

	private let settings: AppSettings
	/// System sounds, made once: short UI sounds play through them without
	/// an audio session, so they never interrupt VoiceOver or other audio.
	private var loaded: [Sound: SystemSoundID] = [:]

	init(settings: AppSettings) {
		self.settings = settings
	}

	/// A favourite, boost, bookmark, vote or other change went through.
	func done() {
		Haptics.confirmed()
		play(.done)
	}

	/// A post or reply went out.
	func sent() {
		Haptics.confirmed()
		play(.sent)
	}

	/// Something the person did didn't work. What went wrong is said too.
	func failed() {
		play(.failed)
	}

	/// Live posts went in above what's being read.
	func newPosts() {
		play(.newPosts)
	}

	private func play(_ sound: Sound) {
		guard settings.uiSounds else { return }
		if let id = loaded[sound] {
			AudioServicesPlaySystemSound(id)
			return
		}
		guard let url = Bundle.main.url(forResource: sound.rawValue, withExtension: "caf") else { return }
		var id: SystemSoundID = 0
		guard AudioServicesCreateSystemSoundID(url as CFURL, &id) == kAudioServicesNoError else { return }
		loaded[sound] = id
		AudioServicesPlaySystemSound(id)
	}
}

extension EnvironmentValues {
	@Entry var feedback: Feedback? = nil
}
