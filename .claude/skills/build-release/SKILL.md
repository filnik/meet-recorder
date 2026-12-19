---
name: build-release
description: Build, notarize and publish a Meet Recorder version for Apple Silicon, verify the public Sparkle update, and prepare the tap cask. Use for /build-release, /build-release 0.1.0 or a request to publish a Meet Recorder release. For a local rehearsal run scripts/release.sh --adhoc.
---

# build-release

Follow [the release guide](../../../docs/developer/releasing.md) from the Meet Recorder repo.

## Rules

- The maintainer performs every Git commit, push and tag operation, including the tap commit and push.
- Publish immutable releases only. Never pass `--draft`, `--prerelease` or `--clobber`. The feed follows
  `releases/latest`. Fix a published asset with a new version and build. Never delete or replace its assets,
  move its tag, or reuse its version.
- Use only Developer ID Application team `V82MZ523W9`. Sign through Keychain without reading, exporting or
  printing secrets. Use Sparkle account `meet-recorder` for signing and verification.
- Get the Apple notarization profile from `NOTARY_PROFILE`. If unset, propose `fan-monitor` because the
  profile works for the Apple account and team across apps. Verify the selected profile before the build.
- Check the GitHub identity with `gh api user --jq .login`. If it is not `filnik`, use
  `GH_CONFIG_DIR=~/.config/gh-personal` on every `gh` invocation and verify the identity again before publishing.
- Use a shell with access to the release Mac's Keychain and network. macOS may ask to allow signing tools
  to use their keys. Verify the downloaded artifact without launching Meet Recorder or installing the cask.

## 1. Preflight

- Run `git fetch origin` and verify the branch is `main` and HEAD equals `origin/main`. Require a clean tree
  except for the first-release change to `UPDATE_PUBLIC_KEY`, if it is the only pending change.
- List published releases and tags. If there is a last release, verify its tag and review the changes since it.
  If both lists are empty, use the first-release path.
- Run `swift test` in the root, `ui/` and `notes/`. Check the signing identity, `NOTARY_PROFILE`, Sparkle
  public key and immutable-release setting using the release guide. The key setup is a maintainer action.
- In `~/Documents/projects/homebrew-tap`, verify the remote is `filnik/homebrew-tap` and the working tree is
  clean and up to date with `origin/main`. Check that Homebrew exposes `style`, `audit` and `livecheck`. Run the cask checks in step 8.
- Stop for failed preflight checks. Report the exact failure and the setup needed to proceed.

## 2. Version

- For the first release, keep `VERSION=0.1.0` and `BUILD=1`. For later releases, use the requested version,
  or bump the patch version from the last published release. Set `BUILD` to one greater than the last published build.
- Change the two version lines in `scripts/bundle.sh`. Check that `v<VERSION>` does not exist either locally
  or remotely and that GitHub has no release for it.

## 3. Notes

Move the relevant entries from `CHANGELOG.md`'s Unreleased section to the dated version section. Write
`dist/release/notes-<VERSION>.md` in English for users. Include the macOS and Apple Silicon requirements and
how to install or update. After the build, add the final DMG SHA-256 to these notes.

## 4. Build

Record the base commit and save `git diff --binary HEAD` before running `scripts/release.sh` with the verified
`NOTARY_PROFILE`. Check the printed paths, the SHA-256 and the verified appcast. Save the exact command printed
by the script for step 6.

## 5. Stop for maintainer commit, tag and push

Show the diff summary and the following commands with the actual version substituted. Wait for the maintainer
to confirm completion. Git commands in this step are for the maintainer.

```sh
git add scripts/bundle.sh CHANGELOG.md
git commit -m "Release Meet Recorder <VERSION>"
git tag -a v<VERSION> -m "Meet Recorder <VERSION>"
git push origin main refs/tags/v<VERSION>
```

Fetch and confirm the remote tag points to the exact version commit and that the committed version and build
match the built bundle. Compare `git diff --binary <base-commit> v<VERSION>` with the pre-build diff.

## 6. Publish

Recheck the GitHub login and the local DMG hash. Run the printed `gh release create` command, including both
assets, `--verify-tag`, `--latest` and the release notes file. If it fails, inspect the remote release state
first. GitHub CLI may have staged one or both assets before the error. Stop if publication state is uncertain.

## 7. Check the public release

Set `version` to the released version and run from the repo root. Apply the GitHub account rule to `gh`.

```sh
gh release view "v$version" --repo filnik/meet-recorder --json url,isImmutable,isDraft,isPrerelease,assets
```

Require immutability, public stable status, and both assets. In a temporary directory, download the latest feed
and the tagged DMG, compare the feed and SHA-256 against the local artifacts, and run Gatekeeper and stapler.

```sh
(
  set -e
  out=dist/release
  check_dir=$(mktemp -d)
  dmg="Meet-Recorder-$version.dmg"
  release=https://github.com/filnik/meet-recorder/releases
  curl -fsSL "$release/latest/download/appcast.xml" -o "$check_dir/appcast.xml"
  curl -fsSL "$release/download/v$version/$dmg" -o "$check_dir/$dmg"
  cmp "$out/appcast.xml" "$check_dir/appcast.xml"
  cmp "$out/$dmg" "$check_dir/$dmg"
  shasum -a 256 "$check_dir/$dmg"
  xcrun stapler validate "$check_dir/$dmg"
  spctl --assess --type open --context context:primary-signature -vv "$check_dir/$dmg"

  mkdir "$check_dir/mount"
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$check_dir/mount" "$check_dir/$dmg"
  trap 'hdiutil detach "$check_dir/mount"' EXIT
  app="$check_dir/mount/Meet Recorder.app"
  codesign --verify --deep --strict --verbose=2 "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute -vv "$app"
  python3 scripts/appcast.py verify "$app/Contents/Info.plist" "$check_dir/$dmg" "$check_dir/appcast.xml" \
    .build/artifacts/sparkle/Sparkle/bin/sign_update meet-recorder
)
```

## 8. Homebrew cask

In the preflighted tap checkout, create `Casks/meet-recorder.rb` from `scripts/cask-template.rb` on the first
release, substituting the version and the verified download SHA-256 for the placeholders. On subsequent
releases, update those two values in the existing cask. Run the following with `cask` set to the absolute path
of the edited file. Expect livecheck to report the new version as current.

```sh
bash -s -- "$cask" <<'SH'
  set -eu
  cask=$1
  export HOMEBREW_NO_AUTO_UPDATE=1
  tap_parent="$(brew --repository)/Library/Taps/local"
  tap_dir="$tap_parent/homebrew-release-check"
  created_parent=
  if mkdir "$tap_parent" 2>/dev/null; then created_parent=1; fi
  if ! mkdir -m 700 "$tap_dir"; then
    if [ -n "$created_parent" ]; then rmdir "$tap_parent"; fi
    exit 1
  fi
  cleanup() {
    rm -rf -- "$tap_dir"
    if [ -n "$created_parent" ]; then rmdir "$tap_parent"; fi
  }
  trap cleanup EXIT

  # Homebrew 7 loads the copy by its qualified name and stores trust only in this temporary tap.
  mkdir "$tap_dir/Casks" "$tap_dir/config"
  cp "$cask" "$tap_dir/Casks/meet-recorder.rb"
  export XDG_CONFIG_HOME="$tap_dir/config"
  checked_cask=local/release-check/meet-recorder
  brew trust --cask "$checked_cask"
  rc=0
  brew style --cask "$checked_cask" || rc=1
  brew audit --cask --strict --online "$checked_cask" || rc=1
  brew livecheck --cask "$checked_cask" || rc=1
  exit "$rc"
SH
```

## 9. Report

Give the maintainer the release URL, version, build, download SHA-256 and public verification results.
Tell users they can choose **Check for updates…** in the popover. List the tap diff and audit results.
Give the maintainer these commands with the actual version substituted, then report if the tap is pending.

```sh
git -C ~/Documents/projects/homebrew-tap add Casks/meet-recorder.rb
git -C ~/Documents/projects/homebrew-tap commit -m "meet-recorder <VERSION>"
git -C ~/Documents/projects/homebrew-tap push
```
