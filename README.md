# Meet Recorder

<p align="center">
  <img src="docs/icon.png" width="56" alt="">
</p>
Record Google Meet calls from your macOS menu bar and turn them into notes with Claude Code or Codex CLI.

## From call to minutes

Follow a fictional pilot review at Fablefen Works, from the recording prompt to the searchable transcript.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/ask-dark.png">
  <img alt="Call rilevata for Foldfin pilot review, with the Registra button" src="docs/images/ask-light.png" width="600">
</picture>

**Start recording.** Meet Recorder detects the call in Chrome. Choose **Registra**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/pill-end-dark.png">
  <img alt="La call sembra finita with a countdown and buttons to continue recording or close now" src="docs/images/pill-end-light.png" width="600">
</picture>

**Close the recording.** Choose **Chiudi ora** when the call ends.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/recap-dark.png">
  <img alt="Foldfin recap with the selected project, questions about the pilot size and shipping criteria, and the Fai le note button" src="docs/images/recap-light.png" width="450">
</picture>

**Ask for notes.** Add your questions in the recap and choose **Fai le note**.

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

**Pre-release.** Build from source today. The first release, 0.1.0, is planned as a notarized Apple Silicon DMG on [GitHub Releases](https://github.com/filnik/meet-recorder/releases), with a Homebrew cask in the maintainer's tap. Both will use the same DMG.

```sh
git clone https://github.com/filnik/meet-recorder.git
cd meet-recorder
scripts/bundle.sh
```

Open `dist/Meet Recorder.app` from Finder. See the [install guide](docs/guide/install.md) for signing, updates and uninstalling.

## Requirements

- macOS 15 or newer and Google Chrome. The planned DMG is arm64. Source builds target the build Mac's architecture.
- Xcode 26 or newer (Swift 6.2) to build from source.
- Optional notes need a signed-in Claude Code or Codex CLI account, whisper.cpp, Python and the bundled `call-notes` skill. See the [notes guide](docs/guide/notes.md) for versions and setup.

## First steps

Setup opens on first launch. It walks through **Schermo**, **Microfono**, **Notifiche**, **Prepara le note**, **Progetti** and **Preferenze**. Choose **Solo registrazione, le note dopo** to skip the two notes screens. Reopen setup from **Impostazioni… → Generali → Riapri configurazione**.

**Apri all'avvio del Mac** is selected by default in first-time setup. **Fine** registers the app as a macOS login item if selected. Automatic update checks are on by default in release builds. The **Generali** pane has both switches, and local builds show that update checks are unavailable.

Join a call in Chrome and choose **Registra** when **Call rilevata** appears. The app's interface is in Italian. The [user guide](docs/README.md) explains the labels and walks through each screen.

## Features

- **Chiedi ogni volta** asks before recording. Choose **Automatico** in Settings to start automatically.
- **Normale** shows the timer and recording alerts. **Discreta** uses compact menu bar marks and suppresses recording alerts and the recording pill. Both modes show the recording prompts when they apply. Choose a default, switch per call or remember a meeting's mode.
- Record the Meet window to HEVC with separate call and microphone audio tracks. Optionally capture keyframes of the screen you present.
- Mark moments from the optional recording pill or with <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>.
- When the call looks over, choose whether to close or keep recording. Afterward, use **Salva…** in the recap to keep the MP4. Unsaved recordings stay in quarantine for seven days by default.
- Choose Claude Code or Codex CLI per project. **Fai le note** starts the run. **Apri le note** and **Trascrizione** open the result and the searchable transcript. Resume the session with **Continua in Claude** or **Continua in Codex**.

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

Check that Meet is open in Chrome and that **System Settings → Privacy & Security → Screen & System Audio Recording** allows Meet Recorder. In the default mode, press **Registra** when prompted. [More causes](docs/FAQ.md#nothing-was-recorded)

### Where are my recordings?

Choose **Apri cartella delle call** in the popover for `~/Movies/Meet/`. Saved MP4s are in the folder you chose under **Salva…**. [Files and folders](docs/guide/files.md)

### Why is Fai le note disabled?

Add a project and choose its engine and account under **Impostazioni… → Progetti**. [Notes setup and errors](docs/guide/notes.md)

See the [full FAQ](docs/FAQ.md) for login, permissions, updates, recording and notes.

## Privacy

Meet Recorder records and transcribes locally and stores logs on your Mac. When you request notes, your CLI sends the transcript and any context it reads to Anthropic (Claude Code) or OpenAI (Codex CLI) under your account. The app has no telemetry. Sparkle checks GitHub for updates in release builds, and notes setup and preparation can download models from Hugging Face. Recording other people may require their consent depending on where the participants are. [Privacy guide](docs/guide/privacy.md)

## Contributing

See [Contributing](CONTRIBUTING.md) and [Support](SUPPORT.md) for bug reports, ideas and pull requests. Report vulnerabilities through [the private security channel](SECURITY.md).

## License

[MIT](LICENSE). The app artwork is included under the same license. See [Third-party notices](THIRD-PARTY-NOTICES.txt) for Sparkle and the optional notes dependencies.
