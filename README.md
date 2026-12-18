# Meet Recorder

[![CI](https://github.com/filnik/meet-recorder/actions/workflows/ci.yml/badge.svg)](https://github.com/filnik/meet-recorder/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**Status:** pre-release. There is no download and no notarized build yet: you build it from source.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/recording-dark.png">
    <img alt="The Meet Recorder popover open under its menu bar icon during a call: elapsed time with the Normale tag, level meters for your microphone and for the call, the Discreta switch, Ricorda per questa riunione, and a Stop button" src="docs/images/recording-light.png" width="400">
  </picture>
</p>

A macOS menu bar app that notices your Google Meet calls in Chrome, records them once you say so (or on its own, if you prefer) and turns them into notes with Claude Code or Codex CLI.

## Installation

When a public build is available, download the Apple Silicon DMG from [GitHub Releases](https://github.com/filnik/meet-recorder/releases/latest) and drag **Meet Recorder** to **Applications**. To build from source:

1. Clone the repository and build the app:

   ```sh
   git clone https://github.com/filnik/meet-recorder.git
   cd meet-recorder
   scripts/bundle.sh
   ```

2. Open `dist/Meet Recorder.app` from Finder, or move it to Applications first. Open the app, not the binary inside it: started from a terminal, the binary would give its permissions to the terminal.
3. Grant the permissions in the first-launch window. If you close it, resume from **Impostazioni… → Generali → Riapri configurazione**. See [Permissions](#permissions).

`bundle.sh` signs with a Developer ID only when the keychain holds one of the team set in `TEAM_ID` at the top of the script, which is the maintainer's. Anyone else gets an ad hoc signature, and macOS then asks for the permissions again after every build. To keep them across builds, put your own team ID in `TEAM_ID`.

**Updates:** choose **Controlla aggiornamenti…** in the menu bar popover of a public build. For a source build, pull the repository and run `scripts/bundle.sh` again.

**Uninstall:** quit the app and delete it, then remove its folders, settings and permissions as listed in the [uninstall guide](docs/guide/install.md#uninstall).

## Requirements

- macOS 15 or newer. The app is built for the architecture of the Mac that builds it.
- Google Chrome. Other browsers are not detected.
- Xcode 26 or newer (Swift 6.2) to build.

Recording needs nothing else. The meeting notes are optional and need:

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code) or [Codex CLI](https://learn.chatgpt.com/docs/cli), logged in;
- the bundled `call-notes` skill, installed by setup, or the development symlink below;
- [whisper.cpp](https://github.com/ggml-org/whisper.cpp)'s `whisper-cli` with the `large-v3-turbo-q5_0` model and the Silero VAD model;
- `python3`;
- iTerm2, only for **Continua in Claude**, **Continua in Codex**, and **Apri in iTerm**.

To install the skill, from the repository folder:

```sh
mkdir -p ~/.claude/skills
ln -s "$(pwd)/skill/call-notes" ~/.claude/skills/call-notes
brew install whisper-cpp
```

The **Prepara le note** screen downloads the default whisper model and the voice detection model into `~/.cache/whisper.cpp/models`. A notes run can also download them on demand. Your own rules and commands go in `skill/call-notes/run.local.json`, which git ignores. Details in the [skill's README](skill/call-notes/README.md) and the [notes guide](docs/guide/notes.md).

## Features

- Notices when you join a Meet call in Chrome and asks before recording: **Registra** (Record) or **Non registrare** (Don't record). Set it to **Automatico** to record on its own. Stops about 20 seconds after you leave.
- Two recording modes: **Normale**, with the red recorder mark and the running time in the menu bar, and **Discreta**, with only a minus or a plus and no time, pill, confirmation or start notification. Choose the default in Settings, change it per call with the eye on the question or while recording (<kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd>), and let a meeting remember its mode.
- Video of the Meet window only, encoded live to HEVC.
- Two audio tracks in one MP4: the call, and your microphone.
- An optional floating pill (**Pannello durante la registrazione** in Settings, off by default) with the time, both levels, **Segna** (mark a moment, <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>) and stop; close it with × and bring it back from the popover.
- Optional keyframes of the screen you present (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>), kept out of the video.
- Per-call working files: keyframes, contact sheets, levels, who spoke when ("me" or "others") and a 16 kHz WAV for transcription.
- An end-of-call recap: the video is not saved unless you choose **Salva…**; until then it stays in quarantine for 7 days.
- Meeting notes run headless using the engine and account selected per project, with your questions answered and quotes checked.
- A notes window with a timeline, decisions, actions, speakers and a searchable transcript.

The app's interface is in Italian; this documentation quotes its labels as they appear.

## First steps

Look for the empty ring in the menu bar: it means the app is waiting for Meet. Join a call in Chrome. After a couple of seconds a notification, the popover and a small panel at the top of the screen say **Call rilevata** (Call detected), and the ring turns red: press **Registra** (Record). A red dot and a timer appear, a notification says **Registrazione avviata** (Recording started) and, with the pill off, the panel confirms it for 3 seconds. To record without any of that, set **Modalità** to **Discreta** in Settings, or press the eye next to **Registra** for one call. When the call ends, the recap keeps the video in quarantine, not saved: choose **Salva…** (Save…) to keep it, until the call folder is deleted.

The [user guide](docs/README.md) walks through each window.

<a id="permissions"></a>

## Permissions

| Permission | What it is for | If denied |
|---|---|---|
| Screen & System Audio Recording | Seeing Chrome's windows, recording the Meet window and the call audio | Nothing is recorded; the popover shows a warning |
| Microphone | Your voice, on the "Tu" track | The microphone track stays silent |
| Notifications | **Registrazione avviata** with **Ferma** / **Ferma e scarta**, and **Note pronte** | No alerts; recording still works |
| Automation (iTerm2) | Opening a notes session in a new iTerm2 tab | The command is copied, or the app tells you to paste it yourself |

The first-launch window asks for the first three; the Automation prompt appears the first time the app opens iTerm2. Change them later in **System Settings → Privacy & Security**, and notifications in **System Settings → Notifications**. The shortcuts use no Accessibility or Input Monitoring permission. The app installs no helper, daemon or login item.

## FAQs

### Nothing was recorded
Meet Recorder starts only when a Chrome window title looks like Meet **and** Chrome is using the microphone, and only while the app is running.

**Solution:** check that the menu bar icon is there, that **Screen & System Audio Recording** is on for Meet Recorder, and that you are in the call in Chrome, not in another browser. More causes in the [FAQ](docs/FAQ.md#nothing-was-recorded).

### macOS asks for the permissions again after every build
The build is signed ad hoc, so macOS sees each build as a new app.

**Solution:** set `TEAM_ID` in `scripts/bundle.sh` to your own team, with its Developer ID Application certificate in your keychain, and build again.

### My voice track is silent
The **Microphone** permission is off.

**Solution:** open **System Settings → Privacy & Security → Microphone**, switch **Meet Recorder** on, and the next recording has your voice.

### Fai le note fails with "Claude Code non trovato"
The notes run `~/.local/bin/claude`; it is missing, or the chosen account is not logged in.

**Solution:** click **Apri in iTerm**. It opens the same notes command in a new iTerm2 tab, in the project and with the account you chose: install Claude Code or log in there, and the notes run in that tab. Details in the [FAQ](docs/FAQ.md#fai-le-note-fails-with-claude-code-non-trovato).

### Where are my recordings?
In `~/Movies/Meet/`, one folder per call, with `latest` pointing to the newest. Unsaved videos are deleted after the quarantine days.

**Solution:** click **Apri cartella delle call** (Open calls folder) in the popover.

More answers in the [FAQ](docs/FAQ.md).

## Privacy

- **Local recording.** Recordings, keyframes, levels, logs and settings are stored in your home folder. See [what is written where](docs/guide/files.md).
- **Notes only when you ask.** When you press **Fai le note** or run a notes command in iTerm2, whisper.cpp transcribes on your Mac and the engine you chose uses your account. Its provider (Anthropic or OpenAI) receives what the skill reads, such as the transcript, your questions, and any keyframes or project files it opens. The video and audio files are not uploaded.
- **Model download.** Setup downloads the default whisper models when you reach **Prepara le note**. If the models are missing when you run notes, they can be downloaded on demand. The download sends no call data.
- **Logs.** The event log keeps the titles of Meet windows, Chrome's audio state and errors, never audio or images, and is deleted after the quarantine days + 1.
- **The people in the call are not told.** Meet Recorder shows nothing to the other participants. Recording a conversation can need everyone's consent where you or they live: tell people you record, and ask first.

## Contributing

Bug reports, ideas and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for building, testing and the code style, and the [developer docs](docs/README.md#developer-docs) for the architecture. Report security problems privately as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE).
