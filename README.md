# Meet Recorder

<p align="center">
  <img src="docs/icon.png" width="56" alt="">
</p>
Record Google Meet calls from your macOS menu bar and turn them into notes with Claude Code or Codex CLI.

## From call to minutes

Follow a fictional pilot review at Fablefen Works, from the recording prompt to the searchable transcript.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/ask-dark.png">
  <img alt="Call detected for Foldfin pilot review, with the Record button" src="docs/images/ask-light.png" width="600">
</picture>

**Start recording.** Meet Recorder detects the call in Chrome. Choose **Record**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/pill-end-dark.png">
  <img alt="Has the call ended? with a countdown and buttons to continue recording or close now" src="docs/images/pill-end-light.png" width="600">
</picture>

**Close the recording.** Choose **Close now** when the call ends.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/recap-dark.png">
  <img alt="Foldfin recap with the selected project, questions about the pilot size and shipping criteria, and the Make notes button" src="docs/images/recap-light.png" width="450">
</picture>

**Ask for notes.** Add your questions in the recap and choose **Make notes**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/notes-minutes-dark.png">
  <img alt="Foldfin minutes answer both questions with timestamped quotes, then list decisions, action owners, an open question and speaking times below the keyframes" src="docs/images/notes-minutes-light.png" width="720">
</picture>

**Read the minutes.** Review decisions and owners, then click a timestamp to replay the source.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/notes-transcript-dark.png">
  <img alt="Foldfin transcript with 48 hours highlighted in Ada Quillfen’s line at 9:12" src="docs/images/notes-transcript-light.png" width="720">
</picture>

**Find the exact words.** Search the transcript for “48 hours” to find the shipping decision.

## Installation

Download the notarized DMG from the [latest GitHub release](https://github.com/filnik/meet-recorder/releases/latest). Open it and drag **Meet Recorder** to **Applications**. Homebrew installs the same DMG:

```sh
brew install --cask filnik/tap/meet-recorder
```

Open Meet Recorder from **Applications** and follow setup.

To build from source:

```sh
git clone https://github.com/filnik/meet-recorder.git
cd meet-recorder
scripts/bundle.sh
```

Open `dist/Meet Recorder.app` from Finder. See the [install guide](docs/guide/install.md) for signing, updates and uninstalling.

## Requirements

- macOS 15.0 (Sequoia) or newer and Google Chrome. The DMG requires Apple Silicon. Source builds target the build Mac's architecture.
- Xcode 26 or newer (Swift 6.2) to build from source.
- Optional notes need a signed-in Claude Code or Codex CLI account, whisper.cpp, Python and the bundled `call-notes` skill. See the [notes guide](docs/guide/notes.md) for versions and setup.

## First steps

Setup opens on first launch. It walks through **Screen & System Audio Recording**, **Microphone**, **Notifications**, **Set up notes**, **Projects** and **Preferences**. On **Set up notes**, the model download starts automatically. Choose **Record only for now** to cancel it and go straight to **Preferences**. Reopen setup from **Settings… → General → Reopen setup**.

**Open at Login** is selected by default in first-time setup. **Done** registers the app as a macOS login item if selected. Automatic update checks are on by default in release builds. The **General** pane has both switches, and local builds show that update checks are unavailable.

Join a call in Chrome and choose **Record** when **Call detected** appears. Meet Recorder follows your preferred language in macOS and supports English and Italian. The [user guide](docs/README.md) walks through each screen.

## Features

- **Ask every time** asks before recording. Choose **Automatic** in Settings to start automatically.
- **Normal** shows the timer and recording alerts. **Discreet** uses compact menu bar marks and suppresses recording alerts and the recording pill. Both modes show the recording prompts when they apply. Choose a default, switch per call or remember a meeting's mode.
- Record the Meet window to HEVC with separate call and microphone audio tracks. While you present your entire screen or a window, the video shows it; you can turn this off.
- Mark moments from the optional recording pill or with <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>.
- When the call looks over, choose whether to close or keep recording. Afterward, use **Save…** in the recap to keep the MP4. Unsaved recordings stay in quarantine for seven days by default.
- Choose Claude Code or Codex CLI per project. **Make notes** starts the run. **Open notes** and **Transcript** open the result and the searchable transcript. Resume the session with **Continue in Claude** or **Continue in Codex**.

## Permissions

| Permission | What it enables | If denied |
|---|---|---|
| Screen & System Audio Recording | Finding the Meet window and recording its video and audio | Recording is unavailable |
| Microphone | Your voice on a separate audio track | Your track is silent |
| Notifications | Alerts for recording and notes | Recording works, and you can answer prompts in the app |
| Automation (iTerm2) | Opening a notes command or continuing a session in iTerm2 | You can copy the command and paste it in a terminal |

Setup explains the first three. macOS asks for Automation when the app first opens an iTerm2 tab. See [Permissions in setup](docs/guide/install.md#first-launch).

## FAQs

### Nothing was recorded

Check that Meet is open in Chrome and that **System Settings → Privacy & Security → Screen & System Audio Recording** allows Meet Recorder. In the default mode, press **Record** when prompted. [More causes](docs/FAQ.md#nothing-was-recorded)

### Where are my recordings?

Choose the folder button at the bottom of the popover for `~/Movies/Meet/`. Saved MP4s are in the folder you chose under **Save…**. [Files and folders](docs/guide/files.md)

### Why is Make notes disabled?

Add a project and choose its engine and account under **Settings… → Projects**. [Notes setup and errors](docs/guide/notes.md)

See the [full FAQ](docs/FAQ.md) for login, permissions, updates, recording and notes.

## Privacy

Meet Recorder records and transcribes locally and stores logs on your Mac. When you request notes, your CLI sends the transcript and any context it reads to Anthropic (Claude Code) or OpenAI (Codex CLI) under your account. The app has no telemetry. Sparkle checks GitHub for updates in release builds, and notes setup and preparation can download models from Hugging Face. Recording other people may require their consent depending on where the participants are. [Privacy guide](docs/guide/privacy.md)

## Contributing

See [Contributing](CONTRIBUTING.md) and [Support](SUPPORT.md) for bug reports, ideas and pull requests. Report vulnerabilities through [the private security channel](SECURITY.md).

## License

[MIT](LICENSE). The app artwork is included under the same license. See [Third-party notices](THIRD-PARTY-NOTICES.txt) for Sparkle and the optional notes dependencies.
