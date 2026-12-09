# Changelog

All notable changes to Meet Recorder are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions will follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html) once the first release is out.

## [Unreleased]

### Added

- Menu bar app that starts recording when you join a Google Meet call in Chrome and stops about 20 seconds after you leave.
- Video of the Meet window only, in HEVC, with two audio tracks: the call and your microphone.
- Floating pill with the time, both levels, marks (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>) and stop; optional keyframes of the screen you present (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>).
- Per-call working files: keyframes, contact sheets, levels, who spoke when and a 16 kHz WAV for transcription.
- End-of-call recap: save the video, or leave it in quarantine for 7 days.
- Meeting notes through Claude Code run headless in the project you pick, and a notes window with timeline, decisions, actions and transcript.
- The `call-notes` Claude Code skill, in `skill/call-notes/`.
- MIT license, security policy, contributing guide, issue forms and CI.

[Unreleased]: https://github.com/filnik/meet-recorder/commits/main
