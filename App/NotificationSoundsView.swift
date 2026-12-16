import AVFoundation
import ClientModel
import MastodonAPI
import SwiftUI
import WebPush

/// The sound per kind of notification, kept where the notification
/// extension reads it.
@MainActor @Observable
final class NotificationSounds {
	private(set) var choices = PushKeychain.soundChoices()
	private(set) var problem: String?

	func sound(for kind: PushAlert) -> PushSound {
		choices.sound(for: kind.rawValue)
	}

	func set(_ sound: PushSound, for kind: PushAlert) {
		var changed = choices
		changed.set(sound, for: kind.rawValue)
		do {
			try PushKeychain.save(changed)
			choices = changed
			problem = nil
		} catch {
			problem = "Couldn't save the sound. Try again."
		}
	}
}

/// One row per kind of notification, each opening its list of sounds.
struct NotificationSoundsView: View {
	let sounds: NotificationSounds

	private static let credit = URL(string: "https://notificationsounds.com") ?? URL(filePath: "/")

	var body: some View {
		Form {
			ForEach(PushModel.kinds, id: \.self) { kind in
				NavigationLink {
					SoundPicker(sounds: sounds, kind: kind)
				} label: {
					LabeledContent {
						Text(sounds.sound(for: kind).name)
							.foregroundStyle(.primary)
					} label: {
						Text(PushModel.title(for: kind))
					}
				}
			}
			Section {
				// CC BY 4.0 asks for credit with a link.
				Link("Sounds from notificationsounds.com, CC BY 4.0", destination: Self.credit)
			}
		}
		.navigationTitle("Notification sounds")
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// Every sound for one kind; picking one plays it, so you choose by ear.
private struct SoundPicker: View {
	let sounds: NotificationSounds
	let kind: PushAlert
	@State private var player = SoundPreview()

	var body: some View {
		Form {
			Picker(PushModel.title(for: kind), selection: Binding(
				get: { sounds.sound(for: kind) },
				set: { sound in
					sounds.set(sound, for: kind)
					player.play(sound)
				}
			)) {
				ForEach(PushSound.all) { sound in
					Text(sound.name).tag(sound)
				}
			}
			.pickerStyle(.inline)
			if let problem = sounds.problem {
				Text(problem)
			}
		}
		.navigationTitle(PushModel.title(for: kind))
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// Plays a sound once to try it. Mixes with VoiceOver and other audio, and
/// plays with the ring switch on silent too: you asked to hear it.
@MainActor
final class SoundPreview {
	private var player: AVAudioPlayer?

	func play(_ sound: PushSound) {
		if sound == .system {
			// The tri-tone, as close as an app gets to the system's choice.
			AudioServicesPlaySystemSound(1007)
			return
		}
		guard let file = sound.fileName,
			let url = Bundle.main.url(forResource: file, withExtension: nil) else {
			player?.stop()
			return
		}
		try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers])
		try? AVAudioSession.sharedInstance().setActive(true)
		player = try? AVAudioPlayer(contentsOf: url)
		player?.play()
	}
}
