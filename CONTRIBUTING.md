# Contributing

Thanks for wanting to help. Meet Recorder has one maintainer, so reviews happen in spare time: expect an answer within a week or two.

Bug reports and feature ideas go in [issues](https://github.com/filnik/meet-recorder/issues/new/choose). Security problems go through [SECURITY.md](SECURITY.md), never a public issue.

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

- Swift 6 with strict concurrency, Apple frameworks only. A new dependency needs a very good reason.
- Four spaces, no tabs. Match the file around your change.
- Tests use Swift Testing, with the name as a sentence in backticks: ``@Test func `starts after five seconds in call and not before`()``. Join clauses with "and", not commas.
- Comments are short `///` lines that say why, not what.
- New logic with a branch, a loop or a parser comes with a small test.
- The skill's Python uses the standard library only.

## The interface is in Italian

The app's labels are in Italian on purpose, and there is no localisation. Keep new labels in Italian and in the same tone. The docs are in English and quote each label as it appears, with a translation the first time.

## Screenshots

The render tools draw every screen with made-up data in light and dark, without running the app:

```sh
(cd ui && swift run render)       # ui/renders/*.png
(cd notes && swift run render)    # notes/renders/*.png
```

Attach the before and after renders to a pull request that changes the UI. To refresh `docs/images/`, follow [Screenshots](docs/developer/building.md#screenshots).

## Pull requests

1. Open an issue first for anything larger than a small fix, so we agree on the approach before you write it.
2. Branch from `main` and keep the pull request to one change.
3. Run the four test commands above; CI has to be green.
4. Update the docs and `CHANGELOG.md` (under **Unreleased**) when the behaviour changes.
5. Never put real recordings, transcripts or notes in the repository, in tests or in screenshots.

Pull requests that add telemetry or network calls to the app, or that send call content anywhere without the user pressing **Fai le note**, will not be merged.
