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
3. embeds Sparkle and signs its helpers and framework before signing the app with hardened runtime. The app signature includes the entitlements in `scripts/MeetRecorder.entitlements`. Local signatures omit the secure timestamp;
4. verifies the app and Sparkle signatures, and checks that Developer ID signatures use `TEAM_ID`.

Version, build number, bundle id, minimum macOS and team are variables at the top of the script.

### Entitlements

| Entitlement | Why |
|---|---|
| `com.apple.security.device.audio-input` | The hardened runtime blocks the microphone without it. |
| `com.apple.security.automation.apple-events` | Opening iTerm2 tabs for **Apri in iTerm** and **Continua in Claude**. |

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

The images in `docs/images/` come from the render tools, which draw every screen with made-up data in light and dark:

```sh
(cd ui && swift run render)      # writes ui/renders/*.png
(cd notes && swift run render)   # writes notes/renders/*.png
```

Both folders are ignored by git. To refresh the docs, copy the chosen renders into `docs/images/` and scale them down, for example:

```sh
sips --resampleWidth 800 ui/renders/popover-recording-light.png --out docs/images/recording-light.png
```

| Image in docs/images | Source render | Width |
|---|---|---|
| `recording-light.png`, `recording-dark.png` | `ui/renders/popover-recording-*.png` | 800 |
| `recap-light.png`, `recap-dark.png` | `ui/renders/popover-recap-*.png` | 760 |
| `pill-light.png`, `pill-dark.png` | `ui/renders/pill-default-*.png` | 700 |
| `ask-light.png`, `ask-dark.png` | `ui/renders/pill-prompt-*.png` | 700 |
| `settings-light.png`, `settings-dark.png` | `ui/renders/settings-light.png`, `settings-dark.png` | 900 |
| `modes-light.png`, `modes-dark.png` | `ui/renders/menubar-modes-*.png` | as rendered |
| `notes-light.png`, `notes-dark.png` | `notes/renders/window-result.png`, `window-result-dark.png` | 900 |

Keep each image under about 500 KB.
