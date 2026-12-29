# Architecture

Meet Recorder is three Swift packages and an app target. The parts meet through files in the call folder and through a small set of models and actions. The binding rules (file shapes, the notes pipeline, `notes.schema.json`) are in **[contracts.md](../contracts.md)**; this page is the map.

## Layout

| Path | Package / target | What it does |
|---|---|---|
| `Sources/MeetRecorderCore` | root, `MeetRecorderCore` | Call detection, capture, the call folder, retention, the event log. No UI. |
| `ui/` | `MeetRecorderUI` | Menu bar label, popover, recap row, pill, Settings, first-launch window, notifications, global shortcuts, save panel. Plus `render`. |
| `notes/` | `MeetRecorderNotes` | The notes pipeline runner and the notes window. Plus `render`. |
| `Sources/MeetRecorderIntegration` | root, `MeetRecorderIntegration` | `AppCoordinator`: core state into UI models, UI actions into the core, notes runs. `CallLibrary` reads call folders, `SetupFlow` coordinates setup, and `SetupResources` manages the model cache and skill copies. |
| `Sources/MeetRecorder` | root, executable | `NSApplication` with the accessory policy, the status item and its popover, the windows and notification delegate, plus Sparkle and the macOS login item. |
| `skill/call-notes/` | Claude Code skill, Python | The `call-notes` skill that the notes run: `SKILL.md`, `run.json`, `notes.schema.json`, `prepare.py` (transcription and speakers), `verify_quotes.py`, and its tests. Copy it from the bundle in setup or link a development copy. Claude uses per-account skills and Codex uses a shared directory. |
| `scripts/` | | Bundling, notarized release packaging, offscreen renders and entitlements. |
| `spike/` | not built by SwiftPM | The throwaway command-line spike that measured detection and capture before the app. |

`ui` and `notes` do not import the root package or each other; the integration target is the only place that sees all three.

## Core

| Type | File | Role |
|---|---|---|
| `SystemProbe` | `SystemProbe.swift` | One snapshot: Chrome windows and displays from ScreenCaptureKit (`SCShareableContent`), and per-process audio input and output from Core Audio's process objects, so the app's own microphone use is not counted as Chrome's. |
| `CallDetector` | `CallDetector.swift` | Pure state machine (no clock, no I/O): `idle` → `pending` → `recording`, or `idle` → `pending` → `asking` → `recording` in `.ask` mode (`accept` / `decline`, withdrawn with `askWithdrawn` 20 s after the call ends), with automatic start after 5 s and an end prompt after 8 s out, keep-alive while the recorded window exists and Chrome holds the input, suppression after a manual stop or 3 failures. Among several Meet windows it takes one with a meeting before Meet's home page and picture-in-picture, and sends `.moved` when the meeting's tab goes to another window. Unit-tested. |
| `Presenting`, `VideoSource` | `Presenting.swift` | Pure. Whether the user is presenting, from Chrome's sharing bar in the snapshot (`CallWindow.role`; the ID of the bar is the identity of the share), which display or window goes into the video (`source`, the only place that decides it: one for each share, the first proven), and whose frames go in at a given time. |
| `CaptureLog`, `CaptureLogReader` | `CaptureLog.swift` | Which display or window Chrome captures, from the lines `replayd` writes in the system log: ScreenCaptureKit does not tell. `CaptureLog` is pure; the reader runs `/usr/bin/log stream` as a child process, only in call (also before the question is answered) or while recording and with the setting on. |
| `RecordingController` | `RecordingController.swift` | `@MainActor @Observable`. Polls every 2 s, feeds the detector, starts and stops the `Recorder`, writes `meta.json`, runs retention, publishes `status`, `levels`, `currentFolder`, `lastFolder` and the open `question`. |
| `Recorder` | `Recorder.swift` | One `SCStream` on the Meet window (`desktopIndependentWindow`) with system audio and microphone; `AVAssetWriter` to fragmented MP4: HEVC (hardware first, default encoder as fallback) and two AAC mono tracks. `follow` moves the stream to another window. A second stream on the presented display or window while the user presents: its frames replace the window's in the video and give their own keyframes. Stops on low disk. |
| `KeyframeDetector`, `Keyframes`, `FramesManifest` | | Pick stills when the picture changes and settles, write JPEGs, contact sheets and the manifest. |
| `Levels`, `VoiceActivity`, `WhisperAudio` | | dBFS per 100 ms per track; me/others segments with the speaker bleed estimated; the 16 kHz WAV gated by "me". |
| `CallFolder`, `CallMeta`, `MarkersFile` | `CallFolder.swift` | Folder naming, `latest` link, markers, quarantine, save and discard, and the `modes` spans of `meta.json`. |
| `RecordingMode`, `ModeChoice`, `MeetingKey`, `MeetingMemory` | `RecordingMode.swift` | Normal and Discreet, where the mode of a call comes from (`default`, `remembered`, `toggled`), and the remembered meetings, keyed on the Meet code else the normalised name, stored as JSON in the defaults (`rememberedMeetings`). |
| `Retention` | `Retention.swift` | Deletes call folders past `delete_after`, keeps saved videos, prunes old logs. |
| `Settings` | `Settings.swift` | Every tunable number, the user-default keys, and `projects.json`. |
| `EventLog` | `EventLog.swift` | JSON-lines log and `os.Logger` with subsystem `dev.neednerd.meetrecorder`. |

## Flow of one call

1. `RecordingController.tick()` takes a snapshot and passes it to `CallDetector.observe`.
2. In `.ask` mode (**Ask every time**) the detector sends `.ask` instead: the controller publishes `question`, and the coordinator always shows it on the pill's panel (`PillModel.prompt`; `updatePill()` shows the recording pill only when **Panel while recording** is on or the user reopened it, and × and **Show panel** set a per-call override that is forgotten when the call is no longer asked about or recorded), posts **Call detected** and maps it to `SessionState.asking` for the popover and to its own menu bar mark (`MenuBarState.Activity.asking`). If the detector sees another Meet window, or the same one on another title, while asking, it sends `.askWithdrawn` then `.ask` again, so an answer or a **Don't record** never carries over to the next call. **Record** calls `recordAskedCall()`, which gets `.start` from `CallDetector.accept`; **Don't record** calls `declineAskedCall()`. Answers carry the question id and act only on the current question. Nothing is captured before `.start`.
   The question carries a mode preset by `ModeChoice.resolve` (the remembered meeting, else `defaultMode`); the eye on the panel calls `setQuestionMode`, and **Record** takes the question's choice.
3. On `.start`, the controller sets `mode` (the accepted question's, the call's own on a retry, else `resolve`), `CallFolder.create` makes the folder and `meta.json` with the first mode span, and `Recorder.start()` opens the stream and the writer. `mode_chosen` is logged.
4. `AppCoordinator` sees `status == .recording`: in Normal posts **Recording started**, shows the 3-second confirmation or the pill if it is wanted; in Discreet none of them. It registers <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>, <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd> and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd> (Carbon `RegisterEventHotKey`, no Accessibility permission). A switch (popover or shortcut) calls `setMode`, which appends to the mode timeline and, when the meeting is remembered with the mode it leaves, updates it; `applyMode()` then takes down the notification and the confirmation and hides or shows the pill. The menu bar label is `MenuBarState(activity:mode:)`, the mode being the call's (`MenuModel.callMode`) or the default; the pulse of the Normal question is eight cached frames swapped by a timer in the app, off with Reduce Motion.
5. When the call looks over, the controller publishes the end prompt. The panel accepts **Keep recording** or **Close now** and can close after its countdown. On `.stop`, the controller sets `.saving`, closes the writer, completes `meta.json`, then off the main actor writes levels, keyframes and sheets, voice activity and the WAV.
6. `lastFolder` changes; the coordinator calls `callFinished`: `keepInQuarantine(declined: true)`, logged as `video_decision` `default_not_saved`, then a `RecapModel` (`CallLibrary.recap`) in `MenuModel.calls` that starts as `VideoState.notSaved`. `MenuModel.calls` holds every call of the last 7 days; `LastCall.next` is the rule that decides whether the recap of the last one is open on the **Now** tab, and `CallAttention.of` what a minimized row says. The last call, the calls seen and the unsent questions are kept in the `calls` default (`CallsMemory`). An older folder in quarantine without `video_declined` reads as not saved too, without being rewritten.
7. **Save…** opens `SaveVideoPanel` (injected as `AppCoordinator.pickDestination`; the popover is held open only while it is in front, with `AppShell.holdPopover`, which the shell counts) and then moves `call.mp4` with `CallFolder.saveVideo`, off the main actor and also from a place it was saved to before. The move goes through a temporary name beside the destination, treats the same file spelled differently as a no-op, and replaces an existing file only once the copy is complete; the coordinator remembers the folder after a success. **Don't save** calls `keepInQuarantine`, or `restoreVideo` (also off the main actor, failure state `VideoState.restoreFailed`) when the video was saved, with a delete date at least a day from now. **Minimize** only closes the recap into its row. A call leaves the list after 7 days, unless it still needs attention, or when its folder is gone.
8. **Make notes** writes `notes-request.json` and starts a `NotesRunner`.

## Notes package

| Type | Role |
|---|---|
| `NotesRunner` | Runs local preparation, the selected notes engine, verification and placement for one call. Restores state from `notes-run.json` and `notes.json`. |
| `NotesExecutables`, `RunCommand`, `NotesPaths` | Discover the tools and assemble process arguments, the account environment and the per-engine skill paths. |
| `ChildProcess` | Runs a child in its own process group with stdin on `/dev/null`. `terminateTree` stops it and its children. |
| `ClaudeStream`, `CodexStream`, `PhaseTracker` | Parse CLI events and advance the five UI steps. |
| `NotesFailure` | Classifies failures such as usage limits, sign-in, Codex isolation, transcription, verification and placement. |
| `ClaudeCommands`, `CodexCommands` | Assemble manual and resume commands. The app can open them in iTerm2. |
| `NotesWindowModel`, `NotesWindowView`, `NotesWindowDelegate` | Present the result, player and searchable transcript, and pause playback when the window closes or minimizes. |

The runner writes notes and proposals. Applying the proposals is an explicit action in the resumed Claude or
Codex session. See the [notes contract](../contracts.md#the-notes-pipeline).

## Setup and distribution

`SetupState` stores the step, optional notes branch and pending first-run login choice. `SetupFlow` persists
the checkpoint as soon as setup is shown, so subsequent launches leave reopening to Settings. It applies the
login choice on **Done** through the service backed by `SMAppService.mainApp`. Setup uses the same executable
discovery as the notes runner and downloads optional models to the local cache.

`SparkleController` starts the updater only when the bundle contains the release-only `SUPublicEDKey`.
The bundle sets GitHub Releases as the feed URL. See [Releasing](releasing.md) and [Privacy](../guide/privacy.md).

## Tests

| Target | Covers |
|---|---|
| `Tests/MeetRecorderCoreTests` | Detector, call folder, retention, levels, voice activity, keyframes, frames manifest, WAV export, recorder audio, user settings |
| `Tests/MeetRecorderIntegrationTests` | The coordinator with the UI and notes models, without starting processes |
| `ui/Tests/MeetRecorderUITests` | Text formats and view state |
| `notes/Tests/MeetRecorderNotesTests` | Runner, notes document, request, stream parsing, phases and errors, commands, with fixtures |
| `skill/call-notes/tests` | The skill's Python scripts (`python3 -m unittest`) |
