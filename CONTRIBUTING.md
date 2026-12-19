# Contributing

Thanks for wanting to help. Meet Recorder has one maintainer, so reviews happen in spare time: expect an answer within a week or two.

Start with the [support guide](SUPPORT.md). Bug reports and feature ideas go in [issues](https://github.com/filnik/meet-recorder/issues/new/choose). Security problems go through [SECURITY.md](SECURITY.md), never a public issue.

## Build and test

You need macOS 15 or newer and Xcode 26 or newer (Swift 6.2: the tests use function names in backticks). SwiftPM fetches Sparkle for the root package.

```sh
swift test                                          # root package: core and integration
(cd ui && swift test)                               # UI package
(cd notes && swift test)                            # notes package, with fixtures
python3 -m unittest discover -s skill/call-notes/tests   # the call-notes skill
```

To run the app, build the bundle with `scripts/bundle.sh --open`; running the binary from a terminal gives the permissions to the terminal. Details in [Building, testing and signing](docs/developer/building.md), and the map of the code in [Architecture](docs/developer/architecture.md).

CI runs the same four commands on every push and pull request.

## Code style

- Swift 6 with strict concurrency. UI and notes use Apple frameworks. Sparkle is the root package’s updater.
- Four spaces, no tabs. Match the file around your change.
- Tests use Swift Testing, with the name as a sentence in backticks: ``@Test func `starts after five seconds in call and not before`()``. Join clauses with "and", not commas.
- Comments are short `///` lines that say why, not what.
- New logic with a branch, a loop or a parser comes with a small test.
- The skill's Python uses the standard library only.

## Interface copy

Meet Recorder follows your preferred language in macOS and supports English and Italian. Add or edit
interface strings in both languages and use the English labels in the documentation. See the
[localization guide](docs/developer/building.md#localization).

## Screenshots

Run `scripts/docs-images.sh` to refresh the offscreen light and dark renders with made-up data.
Attach before and after renders to a pull request that changes the UI.
[Render documentation](docs/developer/building.md#screenshots)

## Pull requests

1. Open an issue first for anything larger than a small fix, so we agree on the approach before you write it.
2. Branch from `main` and keep the pull request to one change.
3. Run the four test commands above; CI has to be green.
4. Update the docs and `CHANGELOG.md` (under **Unreleased**) when the behaviour changes.
5. Never put real recordings, transcripts or notes in the repository, in tests or in screenshots.

Keep recording and transcription local. The [privacy guide](docs/guide/privacy.md) describes the network behavior users opt into and the update checks.
