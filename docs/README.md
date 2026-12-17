# Meet Recorder documentation

## User guide

- [Install, first launch and uninstall](guide/install.md): building the app, signing, the permissions, updates, removing everything.
- [Recording a call](guide/recording.md): when recording starts and stops, Normale and Discreta, remembered meetings, the menu bar icon, the popover, the pill, marks and the presented screen.
- [After the call: the recap](guide/after-the-call.md): saving the video or leaving it in quarantine, the last 7 days.
- [Meeting notes](guide/notes.md): what the notes need, projects, the five steps, errors, the notes window.
- [Settings](guide/settings.md) covers login items, update checks, projects, the save folder, quarantine days and the hidden title pattern.
- [Files and folders](guide/files.md): what each call folder holds, logs, network.
- [FAQ](FAQ.md): answers by symptom.

<a id="developer-docs"></a>

## Developer docs

- [Building, testing and signing](developer/building.md): toolchain, packages, `bundle.sh`, entitlements, refreshing the screenshots.
- [Releasing](developer/releasing.md) covers the notarized DMG, Sparkle appcast and Homebrew cask.
- [Architecture](developer/architecture.md): the packages, the core types, the flow of one call, the notes runner.
- [Logs and debugging](developer/debugging.md): the event log, why detection did not trigger, the notes log.
- [Contracts between the parts](contracts.md): the call folder files, the notes pipeline and the notes schema.
- [The call-notes skill](../skill/call-notes/README.md): what the skill does, its files, the whisper models and `run.local.json`.
- [Contributing](../CONTRIBUTING.md): pull requests, code style and the tests CI runs.
