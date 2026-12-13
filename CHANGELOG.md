# Changelog

All notable changes to Meet Recorder are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions will follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html) once the first release is out.

## [Unreleased]

### Added

- Menu bar app that notices when you join a Google Meet call in Chrome, records it and stops about 20 seconds after you leave.
- Video of the Meet window only, in HEVC, with two audio tracks: the call and your microphone.
- Floating pill with the time, both levels, marks (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>) and stop; optional keyframes of the screen you present (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>).
- Per-call working files: keyframes, contact sheets, levels, who spoke when and a 16 kHz WAV for transcription.
- End-of-call recap: save the video, or leave it in quarantine for 7 days.
- Meeting notes through Claude Code run headless in the project you pick, and a notes window with timeline, decisions, actions and transcript.
- The `call-notes` Claude Code skill, in `skill/call-notes/`.
- MIT license, security policy, contributing guide, issue forms and CI.
- Asks before recording: when a Meet call is found, a floating panel, a notification and the popover ask **Registra** or **Non registrare**, and nothing is captured before **Registra**. **Avvio della registrazione** in Settings switches to **Automatico**, the previous behaviour.

### Fixed

- After **Non salvare** the recap row shows **Non salvato: si cancella il …** with the delete date in place of the two buttons, instead of only a slightly darker button.

- Stop and "Ferma e scarta" pressed while a recording is starting are no longer lost.
- A capture failure during the start ends the recording instead of leaving it shown as recording.
- Stopping and quitting no longer hang on a screen capture that does not answer.
- Quitting while a recording is starting closes it properly.
- Quitting during a recording takes down the "Registrazione avviata" notification.
- After a notes run failed on a missing project folder or on Claude, "Rifai le note" (in the recap row or the notes window) and a relaunch go back to the project choice, so the notes run with the current settings.
- A failed notes run restored after a relaunch shows the project path and the usage limit's reset time again.
- Quitting during the download of the voice activity model no longer leaves whisper-cli running.
- The quote check reads accented words: accurate quotes with accents pass, and quotes that differ in an accented word fail.
- "Copia comando" copies nothing while there is no project.

[Unreleased]: https://github.com/filnik/meet-recorder/commits/main
