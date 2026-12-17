# Architecture

Meet Recorder is three Swift packages and an app target. The parts meet through files in the call folder and through a small set of models and actions. The binding rules (file shapes, the notes pipeline, `notes.schema.json`) are in **[contracts.md](../contracts.md)**; this page is the map.

## Layout

| Path | Package / target | What it does |
|---|---|---|
| `Sources/MeetRecorderCore` | root, `MeetRecorderCore` | Call detection, capture, the call folder, retention, the event log. No UI. |
| `ui/` | `MeetRecorderUI` | Menu bar label, popover, recap row, pill, Settings, first-launch window, notifications, global shortcuts, save panel. Plus `render`. |
| `notes/` | `MeetRecorderNotes` | The notes pipeline runner and the notes window. Plus `render`. |
| `Sources/MeetRecorderIntegration` | root, `MeetRecorderIntegration` | `AppCoordinator`: core state into UI models, UI actions into the core, notes runs. `CallLibrary`: reads call folders into UI models. `SystemPermissions`. |
| `Sources/MeetRecorder` | root, executable | `NSApplication` with the accessory policy, the status item and its popover, the windows, the notification delegate. |
| `skill/call-notes/` | Claude Code skill, Python | The `call-notes` skill that the notes run: `SKILL.md`, `run.json`, `notes.schema.json`, `prepare.py` (transcription and speakers), `verify_quotes.py`, and its tests. Installed by linking it into `~/.claude/skills/`. |
| `scripts/` | | `bundle.sh` and the entitlements. |
| `spike/` | not built by SwiftPM | The throwaway command-line spike that measured detection and capture before the app. |

`ui` and `notes` do not import the root package or each other; the integration target is the only place that sees all three.

## Core

| Type | File | Role |
|---|---|---|
| `SystemProbe` | `SystemProbe.swift` | One snapshot: Chrome windows from ScreenCaptureKit (`SCShareableContent`), and per-process audio input and output from Core Audio's process objects, so the app's own microphone use is not counted as Chrome's. |
| `CallDetector` | `CallDetector.swift` | Pure state machine (no clock, no I/O): `idle` → `pending` → `recording`, or `idle` → `pending` → `asking` → `recording` in `.ask` mode (`accept` / `decline`, withdrawn with `askWithdrawn` 20 s after the call ends), with start after 5 s, stop after 20 s out, keep-alive while the recorded window exists and Chrome holds the input, suppression after a manual stop or 3 failures. Unit-tested. |
| `RecordingController` | `RecordingController.swift` | `@MainActor @Observable`. Polls every 2 s, feeds the detector, starts and stops the `Recorder`, writes `meta.json`, runs retention, publishes `status`, `levels`, `currentFolder`, `lastFolder` and the open `question`. |
| `Recorder` | `Recorder.swift` | One `SCStream` on the Meet window (`desktopIndependentWindow`) with system audio and microphone; `AVAssetWriter` to fragmented MP4: HEVC (hardware first, default encoder as fallback) and two AAC mono tracks. A second stream on the main display, only for keyframes, when "present" is on. Stops on low disk. |
| `KeyframeDetector`, `Keyframes`, `FramesManifest` | | Pick stills when the picture changes and settles, write JPEGs, contact sheets and the manifest. |
| `Levels`, `VoiceActivity`, `WhisperAudio` | | dBFS per 100 ms per track; me/others segments with the speaker bleed estimated; the 16 kHz WAV gated by "me". |
| `CallFolder`, `CallMeta`, `MarkersFile` | `CallFolder.swift` | Folder naming, `latest` link, markers, quarantine, save and discard, and the `modes` spans of `meta.json`. |
| `RecordingMode`, `ModeChoice`, `MeetingKey`, `MeetingMemory` | `RecordingMode.swift` | Normale and Discreta, where the mode of a call comes from (`default`, `remembered`, `toggled`), and the remembered meetings, keyed on the Meet code else the normalised name, stored as JSON in the defaults (`rememberedMeetings`). |
| `Retention` | `Retention.swift` | Deletes call folders past `delete_after`, keeps saved videos, prunes old logs. |
| `Settings` | `Settings.swift` | Every tunable number, the user-default keys, and `projects.json`. |
| `EventLog` | `EventLog.swift` | JSON-lines log and `os.Logger` with subsystem `dev.neednerd.meetrecorder`. |

## Flow of one call

1. `RecordingController.tick()` takes a snapshot and passes it to `CallDetector.observe`.
2. In `.ask` mode (**Chiedi ogni volta**) the detector sends `.ask` instead: the controller publishes `question`, and the coordinator always shows it on the pill's panel (`PillModel.prompt`; `updatePill()` shows the recording pill only when **Pannello durante la registrazione** is on or the user reopened it, and × and **Mostra pannello** set a per-call override that is forgotten when the call is no longer asked about or recorded), posts **Call rilevata** and maps it to `SessionState.asking` for the popover and to its own menu bar mark (`MenuBarState.Activity.asking`). If the detector sees another Meet window, or the same one on another title, while asking, it sends `.askWithdrawn` then `.ask` again, so an answer or a **Non registrare** never carries over to the next call. **Registra** calls `recordAskedCall()`, which gets `.start` from `CallDetector.accept`; **Non registrare** calls `declineAskedCall()`. Answers carry the question id and act only on the current question. Nothing is captured before `.start`.
   The question carries a mode preset by `ModeChoice.resolve` (the remembered meeting, else `defaultMode`); the eye on the panel calls `setQuestionMode`, and **Registra** takes the question's choice.
3. On `.start`, the controller sets `mode` (the accepted question's, the call's own on a retry, else `resolve`), `CallFolder.create` makes the folder and `meta.json` with the first mode span, and `Recorder.start()` opens the stream and the writer. `mode_chosen` is logged.
4. `AppCoordinator` sees `status == .recording`: in Normale posts **Registrazione avviata**, shows the 3-second confirmation or the pill if it is wanted; in Discreta none of them. It registers <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>, <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd> and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd> (Carbon `RegisterEventHotKey`, no Accessibility permission). A switch (popover or shortcut) calls `setMode`, which appends to the mode timeline and, when the meeting is remembered with the mode it leaves, updates it; `applyMode()` then takes down the notification and the confirmation and hides or shows the pill. The menu bar label is `MenuBarState(activity:mode:)`, the mode being the call's (`MenuModel.callMode`) or the default; the pulse of the Normale question is eight cached frames swapped by a timer in the app, off with Reduce Motion.
5. On `.stop`, the controller sets `.saving`, closes the writer, completes `meta.json`, then off the main actor writes levels, keyframes and sheets, voice activity and the WAV.
6. `lastFolder` changes; the coordinator calls `callFinished`: `keepInQuarantine(declined: true)`, logged as `video_decision` `default_not_saved`, then a recap row (`CallLibrary.recap`) that starts as `VideoState.notSaved`. An older folder in quarantine without `video_declined` reads as not saved too, without being rewritten.
7. **Salva…** opens `SaveVideoPanel` (injected as `AppCoordinator.pickDestination`; the popover is held open only while it is in front, with `AppShell.holdPopover`, which the shell counts) and then moves `call.mp4` with `CallFolder.saveVideo`, off the main actor and also from a place it was saved to before. The move goes through a temporary name beside the destination, treats the same file spelled differently as a no-op, and replaces an existing file only once the copy is complete; the coordinator remembers the folder after a success. **Non salvare** calls `keepInQuarantine`, or `restoreVideo` (also off the main actor, failure state `VideoState.restoreFailed`) when the video was saved, with a delete date at least a day from now. **Minimizza** only removes the row, and the call is then listed in **Ultimi 7 giorni**. Rows are removed only by **Minimizza** or when their folder is gone.
8. **Fai le note** writes `notes-request.json` and starts a `NotesRunner`.

## Notes package

| Type | Role |
|---|---|
| `NotesRunner` | Runs the three phases of the contract for one call folder and publishes `idle` / `running` / `done` / `failed`. Restores the last state from `notes-run.json` and `notes.json` after a relaunch. |
| `RunCommand`, `NotesPaths` | The argv and environment of each process: `python3 prepare.py`, `claude -p "/call-notes <folder>"` with `--output-format stream-json --json-schema …` and the flags from the skill's `run.json`, and `verify_quotes.py --strict`. `PATH` gets `/opt/homebrew/bin` and `~/.local/bin` first, `CLAUDE_CONFIG_DIR` the project's account; `CLAUDECODE` is dropped. |
| `ChildProcess` | A child in its own process group with stdin on `/dev/null`; `terminateTree` stops it and its children. |
| `ClaudeStream`, `PhaseMapper`, `PhaseTracker` | Parse the stream-json events; map tool calls to the four UI steps, forward only. |
| `ErrorClassifier`, `NotesFailure` | Usage limit, not found or logged out, minute failed, transcription failed, interrupted, project folder missing. |
| `ClaudeCommands` | The manual and resume commands, and `osascript` to open an iTerm2 tab. |
| `NotesWindowModel`, `NotesWindowView` | The notes window: timeline, sections, transcript, player. |
| `NotesWindowDelegate` | Pauses the player when the window, which is kept after closing, closes or goes to the Dock. |

The runner never applies the skill's proposals; that happens only in the resumed session of **Continua in Claude**.

## The skill and the external pieces

The app reads the skill from `~/.claude/skills/call-notes/`, which is a link to `skill/call-notes/` in your clone (see the [skill's README](../../skill/call-notes/README.md)). Outside the repository the notes need whisper.cpp's `whisper-cli` and its models, and the Claude Code CLI. The interface between the app and the skill is fixed in [contracts.md](../contracts.md#the-notes-pipeline).

## Tests

| Target | Covers |
|---|---|
| `Tests/MeetRecorderCoreTests` | Detector, call folder, retention, levels, voice activity, keyframes, frames manifest, WAV export, recorder audio, user settings |
| `Tests/MeetRecorderIntegrationTests` | The coordinator with the UI and notes models, without starting processes |
| `ui/Tests/MeetRecorderUITests` | Text formats and view state |
| `notes/Tests/MeetRecorderNotesTests` | Runner, notes document, request, stream parsing, phases and errors, commands, with fixtures |
| `skill/call-notes/tests` | The skill's Python scripts (`python3 -m unittest`) |
