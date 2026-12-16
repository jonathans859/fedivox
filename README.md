# Fedivox

A VoiceOver-first Mastodon client for iPhone and iPad, written in Swift.

Post templates decide what VoiceOver reads for each post, so you hear what matters to
you first. Sound cues and hardware keyboard shortcuts are optional extras, never the
only way to get something done.

## Status

Early development. The roadmap is in [PLAN.md](PLAN.md), and the work for the current
milestone is in [GitHub Issues](https://github.com/jonathans859/fedivox/issues).

## Layout

| Path | What it is |
|---|---|
| `Core/` | Swift package, platform-neutral. `MastodonAPI` is the Mastodon client, `ClientModel` holds text, templates, settings and view models. Tested on Linux and Windows |
| `App/` | The SwiftUI app. `project.yml` generates the Xcode project with XcodeGen |

## Building

```sh
git clone https://github.com/jonathans859/fedivox
cd Core && swift test          # works on macOS, Linux and Windows
xcodegen generate              # macOS only, then open Fedivox.xcodeproj
```

## License

MIT, see [LICENSE](LICENSE).

The notification and in-app sounds come from [Notification Sounds](https://notificationsounds.com) and are licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Their levels were evened out (peaks at -1 dBFS) and they were converted to CAF.
