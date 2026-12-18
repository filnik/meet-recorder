# Building, testing and signing

## Toolchain

- macOS 15 or newer, Xcode 26 or newer (Swift 6.2). The manifests say `swift-tools-version: 6.0`, but the tests name functions in backticks, which needs Swift 6.2.
- The root package fetches Sparkle 2 through SwiftPM. The UI and notes packages use Apple frameworks, and the skill's Python uses the standard library.

If you work from inside a sandboxed agent (Claude Code's sandbox, for example), run SwiftPM, `security` and `codesign` outside the sandbox: they write outside the working folder or read the keychain.

## Packages

| Package | Path | Products |
|---|---|---|
| `MeetRecorder` (root) | `Package.swift` | the `MeetRecorder` executable; targets `MeetRecorderCore`, `MeetRecorderIntegration`, `MeetRecorder` |
| `MeetRecorderUI` | `ui/Package.swift` | the `MeetRecorderUI` library and the `render` tool |
| `MeetRecorderNotes` | `notes/Package.swift` | the `MeetRecorderNotes` library and a `render` target |

The root package depends on `ui` and `notes` by local path. `ui` and `notes` do not depend on the root package or on each other. See [Architecture](architecture.md).

## Build and test

```sh
swift build                      # root package, debug
swift test                       # root tests: core and integration
(cd ui && swift test)            # UI package tests
(cd notes && swift test)         # notes package tests, with fixtures
python3 -m unittest discover -s skill/call-notes/tests   # the call-notes skill
```

CI ([`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)) runs the same four commands on every pull request and every push to `main`, on GitHub's `macos-15` runner with Xcode 26.3. The release bundle is not built or signed in CI.

Running the debug binary directly (`swift run MeetRecorder`) has no app bundle: notifications are switched off, and macOS gives the permissions to your terminal. Use the bundle for real runs.

## Bundle

```sh
scripts/bundle.sh                # dist/Meet Recorder.app
scripts/bundle.sh --open         # then quit the running copy and open the new one
```

The script:

1. builds the root package in release mode;
2. creates `dist/Meet Recorder.app` with an `Info.plist` containing the bundle id, version and build from the script, the macOS minimum, `LSUIElement`, development region `it`, and usage strings for the microphone and Apple Events;
3. copies the app icon, skill, MIT license and [third-party notices](../../THIRD-PARTY-NOTICES.txt) into Resources, embeds Sparkle and signs its helpers and framework before signing the app with hardened runtime. The app signature includes the entitlements in `scripts/MeetRecorder.entitlements`. Local signatures omit the secure timestamp;
4. verifies the app and Sparkle signatures, and checks that Developer ID signatures use `TEAM_ID`.

Version, build number, bundle id, minimum macOS and team are variables at the top of the script.

### Entitlements

| Entitlement | Why |
|---|---|
| `com.apple.security.device.audio-input` | The hardened runtime blocks the microphone without it. |
| `com.apple.security.automation.apple-events` | Opening iTerm2 tabs for **Apri in iTerm** and **Continua in Claude** or **Continua in Codex**. |

The app is not sandboxed. Screen recording needs no entitlement; it is a TCC permission granted by the user.

### Signing identity

| Keychain | Result |
|---|---|
| One "Developer ID Application" certificate of `TEAM_ID` | Signed with it (by hash). TCC grants survive rebuilds. |
| More than one | The script exits and lists them; set `SIGN_IDENTITY` to one of the hashes. |
| None | Ad hoc. TCC asks again after every build. |

`SIGN_IDENTITY` only chooses among the certificates of `TEAM_ID`. To sign with another team, change `TEAM_ID`.

### Notarization and releases

`scripts/release.sh` builds the Developer ID-signed Apple Silicon DMG and handles notarization, stapling and Sparkle signing. Use `scripts/release.sh --adhoc` to create a local DMG without opening windows. See the [release guide](releasing.md).

## Screenshots

Regenerate every documentation image and the README icon from the repository root:

```sh
scripts/docs-images.sh
```

The script draws the UI and notes views offscreen from mock data, in light and dark. It uses the two Swift
`render` executables and the same icon source as the bundle. It stages the selected images before copying
them into `docs/images/`. Review both appearances and use those files as `<picture>` pairs with descriptive
alt text. For other states, run `swift run --package-path ui render` or `swift run --package-path notes render`
from the root and pass an output directory if needed.
