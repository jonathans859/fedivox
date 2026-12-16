import Foundation

/// The language to read a post in, as its BCP 47 tag, or nil to keep the
/// device's voice: for untagged posts and posts in the device's language.
///
/// VoiceOver switches voice for a whole element (from SwiftUI's locale),
/// but ignores a language attribute on part of a label (device-tested,
/// iOS 26), so the whole post is read in its language.
public func readingLanguage(of tag: String?, device: String?) -> String? {
	guard let tag, !tag.isEmpty else { return nil }
	let base = tag.split(separator: "-").first.map(String.init)?.lowercased()
	let deviceBase = device?.split(separator: "-").first.map(String.init)?.lowercased()
	return base == deviceBase ? nil : tag
}
