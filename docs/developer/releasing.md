# Releasing Meet Recorder

The first public release, 0.1.0, is pending. The release script builds an arm64 DMG for macOS 15 or newer with the stapled app and a link to Applications.
Publish the DMG and its Sparkle appcast together on [GitHub Releases](https://github.com/filnik/meet-recorder/releases).
The repository's [build-release skill](../../.claude/skills/build-release/SKILL.md) runs this workflow.

## Set up the release Mac once

1. Install Xcode, Python 3.9 or newer, GitHub CLI and Homebrew. In Keychain, install a **Developer ID Application** identity
   for team **V82MZ523W9**. Use `security find-identity -v -p codesigning` to check the identity. If the team has
   several valid certificates, set `SIGN_IDENTITY` to the chosen certificate's hash.
2. Configure a notarytool profile for this team and enter the app-specific password at the prompt.

   ```sh
   xcrun notarytool store-credentials meet-recorder --apple-id YOUR_APPLE_ID --team-id V82MZ523W9
   export NOTARY_PROFILE=meet-recorder
   xcrun notarytool history --keychain-profile "$NOTARY_PROFILE"
   ```

   You can also use an existing profile for the same team.
3. Generate the Sparkle key in the separate Keychain account `meet-recorder`. Paste the printed **public key**
   into `UPDATE_PUBLIC_KEY` in [scripts/bundle.sh](../../scripts/bundle.sh). Keep the signing key in Keychain and make a protected offline backup for release continuity.

   ```sh
   swift build -c release
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account meet-recorder
   ```

4. In the GitHub repository's Settings, confirm **Release immutability** is enabled in the Releases section.
   Use `GH_CONFIG_DIR=~/.config/gh-personal` with every `gh` command and confirm the account first with
   `GH_CONFIG_DIR=~/.config/gh-personal gh api user --jq .login`.
   [GitHub's immutability setup](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/establish-provenance-and-integrity/prevent-release-changes)
5. Have a clean, up-to-date checkout of `filnik/homebrew-tap` at `~/Documents/projects/homebrew-tap`.
   The first release creates `Casks/meet-recorder.rb` from [the cask template](../../scripts/cask-template.rb).

## Build and publish

1. Start on `main` at `origin/main` with a clean tree or just the first-time change to `UPDATE_PUBLIC_KEY`.
   Run the [four test suites](building.md#build-and-test). Check the last
   published tag and changes since it. The first release uses `VERSION=0.1.0` and `BUILD=1`. For later releases,
   change only the `VERSION=` and `BUILD=` values in `scripts/bundle.sh` and increment the build number every time.
2. Move the relevant changelog entries to the versioned section and write user-facing release notes in
   `dist/release/notes-<version>.md`. Include the DMG SHA-256 printed by the next step.
3. Run `scripts/release.sh` with `NOTARY_PROFILE` exported. The script signs the
   Sparkle helpers, the framework and the app with hardened runtime and secure timestamps. It submits a ZIP of
   the app to Apple, staples the app, then builds, signs, notarizes and staples the DMG. It signs that finished
   DMG with Sparkle and writes and verifies `appcast.xml`. It prints a `gh release create` command with both assets.
4. The maintainer commits and pushes the version and changelog, then creates and pushes `v<version>` at that
   commit. Verify the remote tag points to that commit before running the printed command with the right GitHub
   account. Publish the release as latest in one command with both assets. `--verify-tag` requires the remote tag.
5. Download the feed via `/releases/latest/download/appcast.xml` and the DMG via its tagged enclosure URL.
   Check immutability, SHA-256, the bundled third-party notices, the Sparkle signature, the stapled tickets
   and Gatekeeper against the downloaded files. The skill gives the exact commands. When the checks pass, update the cask with the downloaded DMG's
   SHA-256 and version. The maintainer commits and pushes the tap change.

Use `gh release create` without `--draft` or `--prerelease` so the feed URL resolves to the new release. Once
published, the assets and tag are immutable. Never use `--clobber` or move or reuse a tag. Fix a published artifact
with a new version and build. [GitHub CLI release documentation](https://cli.github.com/manual/gh_release_create)

The macOS build and signing run on the release Mac. Immutable releases provide a GitHub release
attestation for the tag and assets. Use `gh release verify v0.1.0` and
`gh release verify-asset v0.1.0 <downloaded-dmg>` with the release account to check them after publication.
[GitHub release verification](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/verify-release-integrity)

## Local release rehearsal

```sh
scripts/release.sh --adhoc
app="dist/release/adhoc/Meet Recorder.app"
codesign --verify --deep --strict --verbose=2 "$app"
codesign --verify --deep --strict --verbose=2 "$app/Contents/Frameworks/Sparkle.framework"
codesign -d --entitlements - "$app"
hdiutil verify dist/release/adhoc/Meet-Recorder-0.1.0-adhoc-UNSIGNED.dmg
```

This mode creates an ad-hoc-signed disk image without Finder, a Sparkle key or notarization. `scripts/bundle.sh`
continues to create the development bundle, with Developer ID when the matching identity is available. Both local
bundles leave Sparkle inactive. A release build stops while the public key is a placeholder.

## Hardened runtime and recording

- The notes runner starts the selected CLI (`claude` or `codex`), `whisper-cli` and `python3` as separate executables via `posix_spawn`.
  Meet Recorder is unsandboxed. The host's library validation covers libraries loaded into its own process.
  Notes tests exercise child spawning and process-tree cancellation with fixtures. A separate hardened command-line
  smoke test using the app's entitlements ran `whisper-cli --help`, Python in isolated mode and a `claude` stub.
  [Apple's hardened runtime documentation](https://developer.apple.com/documentation/security/hardened-runtime)
- ScreenCaptureKit still requires the user's Screen & System Audio Recording permission. The existing
  `com.apple.security.device.audio-input` entitlement and `NSMicrophoneUsageDescription` cover microphone access,
  subject to the user's permission. The Apple Events entitlement and usage string cover opening iTerm tabs.
  [Apple's audio input entitlement documentation](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input)
- The local rehearsal checks the signatures of the app, Sparkle and both update helpers. The app signature has
  hardened runtime and carries exactly the two entitlements from `scripts/MeetRecorder.entitlements`.
  Before shipping, a maintainer can verify live capture and the notes pipeline with a test call on the signed build.
