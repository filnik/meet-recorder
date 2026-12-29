# Meet Recorder documentation

Meet Recorder follows your preferred language in macOS and supports English and Italian. This guide uses the English labels.

## User guide

- [Install, first launch and uninstall](guide/install.md): DMG, Homebrew, source builds, the six setup screens, login, updates and removal.
- [Recording a call](guide/recording.md): when recording starts and stops, Normal and Discreet, remembered meetings, the menu bar icon, the popover, the pill, marks and the screen or window you present.
- [After the call: the recap](guide/after-the-call.md): saving the video or leaving it in quarantine, minimized calls, the Recordings tab.
- [Meeting notes](guide/notes.md): what the notes need, projects, the five steps, errors, the notes window.
- [Settings](guide/settings.md) covers login items, update checks, projects, the save folder, quarantine days and the hidden title pattern.
- [Files and folders](guide/files.md): what each call folder holds and when logs are deleted.
- [Privacy](guide/privacy.md) covers local data, the notes providers, updates, model downloads and recording consent.
- [FAQ](FAQ.md) and [Support](../SUPPORT.md) help with troubleshooting and reports.

<a id="developer-docs"></a>

## Developer docs

- [Building, testing and signing](developer/building.md): toolchain, packages, `bundle.sh`, entitlements, regenerating the offscreen renders.
- [Releasing](developer/releasing.md) covers the notarized DMG, Sparkle appcast and Homebrew cask.
- [Architecture](developer/architecture.md): the packages, the core types, the flow of one call, the notes runner.
- [Logs and debugging](developer/debugging.md): the event log, why detection did not trigger, the notes log.
- [Contracts between the parts](contracts.md): the call folder files, the notes pipeline and the notes schema.
- [Call-notes evaluations](developer/evals.md) covers synthetic calls, checks and headless model runs.
- [The call-notes skill](../skill/call-notes/README.md): what the skill does, its files, the whisper models and `run.local.json`.
- [Contributing](../CONTRIBUTING.md): pull requests, code style and the tests CI runs.
