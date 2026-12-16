# Plan / Roadmap

This file holds the roadmap, the decisions and the background. Only the current
milestone has GitHub Issues (https://github.com/jonathans859/fedivox/issues); the
next milestone's issues are created when it starts.

Status: **M2 done, TestFlight running (2026-12-15). Working on M3.**

## Decisions made

| Topic | Decision |
|---|---|
| Name | **Fedivox** (decided 2026-12-15). Bundle ID `com.jonathan859.fedivox`, private repo `jonathans859/fedivox`, MIT |
| Code | Our own Swift code, an independent project. Other clients are a reference for behaviour only: nothing copied, so no credits are owed (decided 2026-12-15) |
| Fedra name | Never used anywhere. Its author asked for this (2026-11-25) |
| Build | Windows only + GitHub Actions macOS runners, testing on device via TestFlight |
| Platforms | iPhone + iPad, iOS 18+ |
| First version | A tiny read-only app (sign in, read the home timeline) |
| Core features | Post templates, sound cues and keyboard/quick-action keys, **and** iOS-native patterns (rotor, custom actions, haptics) |
| Push | Wanted. User hosts the relay container on one of their servers (M8). One relay for all their apps: the APNs key covers the whole team, and each app's registration names its bundle ID (decided 2026-12-15). Host: `push.jonathan859.com`, set up by the user 2026-12-15. ntfy can't stand in: its iOS pushes reach the ntfy app (through ntfy.sh's own APNs key), never another app |
| Language | English only |
| Templates | Jinja-style syntax (`{{ var }}`, `{% if %}`), our own variable set and default templates |
| Module names | Describe the code (`MastodonAPI`, `ClientModel`), never the app's name |
| Tasks | GitHub Issues for the current milestone only |
| Indentation | Tabs |

### Lessons from the first attempt (fedra-ios, deleted 2026-12-15)

- Pick the name, and ask the authors of the project you're inspired by, before the
  repo, bundle ID or module names exist.
- Look at the code before planning around it. A Rust-core fork was planned into 12
  issues and dropped the same day once upstream turned out to be one binary with the
  core tangled into the wx UI.
- Don't write issues for milestones that are months away. They go stale or get closed
  unused.

## Behaviour references (internal)

Other accessible clients are worth studying for *what* a feature should do. We read
them, then write our own code, wording, templates and sounds. Nothing is copied.

- Fedra for Windows (github.com/trypsynth/fedra): its user manual for the feature
  list and shortcuts, and its source for which Mastodon endpoints and settings a
  full client needs.
- Mastodon's own API docs (docs.joinmastodon.org) are the authority for the API.

## Milestones

### M0 – Repository skeleton
- [x] README + LICENSE (MIT)
- [x] `.gitignore`, `.gitattributes`, `.editorconfig`
- [x] `Core` Swift package skeleton (`MastodonAPI`, `ClientModel`), `swift test` green on Windows
- [x] `project.yml` (XcodeGen) with a placeholder SwiftUI app, bundle ID
- [x] CI: Linux `swift test` + macOS unsigned simulator build
- [x] App Store Connect app record (6847541159) + TestFlight via apple-ci. Internal group "Core" (Jonathan, Leon Schnur) gets every push to main

### M1 – Swift Mastodon client (MastodonAPI)
- [x] `HTTPTransport` protocol + URLSession implementation (FoundationNetworking on Linux/Windows) + fake transport for tests
- [x] Codable models: Status, Account, Notification, MediaAttachment, Poll, Mention, Tag, CustomEmoji, Instance
- [x] Endpoints for M3: verify credentials, home timeline, single status, context; `max_id`/`min_id` pagination via the `Link` header
- [x] OAuth calls: register app, build authorize URL, exchange code for token (the UI part comes in M3)
- [x] Typed errors (offline, unauthorised, rate limit, server error) with messages written for speech
- [x] JSON fixtures from a real instance, tests on Linux + Windows

### M2 – Text and templates (ClientModel)
- [x] HTML to plain text for VoiceOver (paragraphs, line breaks, links, mentions, hashtags). Our own small parser: real post HTML only uses `p`, `br`, `span` and `a`
- [x] Template engine: Jinja-style subset (`{{ var }}`, `{% if %}…{% endif %}`). Falls back to `author: content` on a syntax error
- [x] Template variables (author, handle, text, times, visibility, counts, media, poll, card, booster, quote_*, ...) built from a Status or a notification, listed in a catalog. Relative times use our own rules (Foundation's relative styles round loosely and differ on Windows)
- [x] Write our default templates (post, boost, notification), tuned for VoiceOver. Quotes are part of the post template; empty lines are dropped
- [x] Settings enums: timestamp format, CW display, emoji in names, sort order

### M3 – Read-only MVP (first TestFlight build)
- [ ] Sign-in: instance field → OAuth via `ASWebAuthenticationSession` → token in Keychain
- [ ] Home timeline: a list where each post is one VoiceOver element, label from the default post template
- [ ] Load more at the end, pull to refresh, keep the reading position
- [ ] Post detail: full text, links, media descriptions, content warning
- [ ] Error and empty states that make sense when spoken
- [ ] VoiceOver walkthrough on device, Accessibility Inspector audit in CI

### M4 – Reading in full
- [ ] Multiple accounts + account switcher
- [ ] Timelines: notifications, mentions, local, federated, bookmarks, favourites, user, hashtag, list
- [ ] Threads (context), profiles, boosts/favourites lists
- [ ] Rotor: switch timelines, jump to links/mentions in a post

### M5 – Interacting
- [ ] Compose / reply / quote, visibility, CW, language
- [ ] Boost, favourite, bookmark, follow/mute/block as custom actions
- [ ] Media upload with alt text (required prompt, as an option)
- [ ] Mention/hashtag suggestions in the composer, VoiceOver-friendly

### M6 – Templates, sounds and keyboard
- [x] Template builder (post/boost/notification), no syntax needed (decided 2026-12-15). The model is done (`TemplateLayout`):
      - A list of parts: fields from the catalog (each with a short description, plus optional text before and after it that only appears when the field has a value), the user's own text, and separators (space, comma, colon, full stop, new line). Empty fields leave no stray separators.
      - Reorder with drag in edit mode **and** the VoiceOver actions "Move up" and "Move down". Each part is one element ("Author", "Comma", "Text: says") with Edit and Delete actions.
      - "Add part" lists the fields with their descriptions, then text and the separators.
      - A live preview below as one element that reads like the real post, with a choice of sample: a plain post, one with a content warning, a boost, a notification. Use recent real posts when signed in.
      - Advanced: write the template in the `{% if %}` syntax instead, with mistakes read out by line. Reset to default.
- [ ] Our own sound pack, each cue toggleable, mixing with VoiceOver via the audio session
- [ ] Hardware keyboard shortcuts, customisable (decided 2026-12-16): defaults follow Fedra's Mac mapping (Command for Ctrl), avoiding chords iOS keeps for itself or its standard menus (Command-C, -B, -I, …). Post shortcuts act on the post VoiceOver is on. Recorded by pressing the keys in Settings › Keyboard.
- [ ] Quick action keys (single letters) — later, as an opt-in: plain letters clash with VoiceOver's single-letter Quick Nav and with typing
- [ ] Haptics as an alternative to sounds

### M7 – Live updates
- [ ] Streaming while the app is in the foreground. New posts must not steal focus
- [ ] Background App Refresh for unread counts

### M8 – Push notifications (relay)  ⚠ original research
- [x] Relay: our own, `jonathans859/webpush-apns-relay` (Go, standard library only, private image on ghcr.io), running at `push.jonathan859.com` (decided 2026-12-16). Mastodon's `webpush-apn-relay` serves one app per deployment and has no licence. Endpoint: `/relay-to/<bundle id>/<production|development>/<device token>/<subscription id>`, bundle ids on an allowed list
- [x] Notification Service Extension: decrypt Web Push on the device (RFC 8291 `aes128gcm`, and the older `aesgcm` draft), keys in the shared Keychain. Decryption lives in Core's `WebPush` module; swift-crypto is a Linux-only dependency so CI tests it (decided 2026-12-16)
- [x] Actionable notifications: reply, favourite and boost on posts, follow back, accept or decline follow requests. Each asks for Face ID on a locked phone; a failure comes back as a notification
- [x] A sound per kind of notification, picked by ear in Settings: 18 sounds the user chose by ear from notificationsounds.com (CC BY 4.0, credited in Settings and the README), after Kenney's Interface Sounds were rejected as too plain (decided 2026-12-16). iOS offers apps no other system tones. The choices live in the shared Keychain group, so the extension reads them without an App Group
- [x] Afterwards: create the skill `mastodon-push-relay`

### M9 – Feature parity extras
- [ ] Lists, filters (server + local), search, polls, scheduled posts, profile editing, follow management, message requests, user aliases

### M10 – App Store
- [ ] Final icon, privacy manifest, App Privacy, screenshots, review notes (test account on an instance)


## Notes: how push works
Mastodon can't talk to APNs. It only speaks **Web Push**:
1. The app asks the instance for a push subscription (`POST /api/v1/push/subscription`) and passes the relay's URL plus a public key and auth secret generated on the device.
2. On every event the instance sends an **encrypted** Web Push message to that URL.
3. The relay passes the still-encrypted message to APNs, using your APNs key (.p8) from the Apple Developer account.
4. On the iPhone a Notification Service Extension decrypts it with the private key from the Keychain and shows the notification.

So the relay is small and **stateless** (no database, no user data, and it can't read posts). In practice it's one Docker container behind HTTPS (for example Caddy/Traefik with a domain). Mastodon's own iOS app uses a relay like this; it's open source (`mastodon/webpush-apn-relay`, Go; checked in M8: one app per deployment, no licence). Running costs: a small VPS or an existing server, a domain, and the APNs key.
