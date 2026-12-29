# Logs and debugging

## The event log

The core writes one JSON object per line to `~/Library/Logs/MeetRecorder/<yyyy-MM-dd>.jsonl` and the same events to the unified log. Files older than the quarantine days + 1 are deleted by retention.

Watch it live:

```sh
log stream --predicate 'subsystem == "dev.neednerd.meetrecorder"'
```

Or follow today's file:

```sh
tail -f ~/Library/Logs/MeetRecorder/$(date +%F).jsonl
```

Events worth knowing:

| Event | When | Useful for |
|---|---|---|
| `launch` | App start | Bundle path, version, screen and microphone permission state, the title pattern, macOS version |
| `windows` | The candidate Chrome windows change | Which titles matched the pattern |
| `audio` | Chrome's audio state changes | Whether Chrome holds the input; which processes use the microphone |
| `in_call` | The detector's inputs change | Why a recording did or did not start (`chrome_window`, `chrome_input`, `keep_alive`, `suppressed`, `asking`) |
| `ask`, `ask_answered`, `ask_withdrawn` | **Ask every time**: a call found, the answer (`record`), the call ended without **Record** | Whether a missing recording was declined or never answered |
| `end_ask`, `end_answered`, `end_timeout`, `end_withdrawn` | **Has the call ended?**: asked (`auto_close`), answered (`close` true for **Close now**, false for **Keep recording**), closed for lack of an answer, or taken back because the call came back | Why a recording stopped, or went on after the call |
| `capture_ended` | The capture of the window stopped after the call was over (`error`, `in_call_now`): a normal end, no warning | Why a closed Meet window did not show **Recording stopped** |
| `start_failed`, `rec_error`, `error` | Something failed | The error and whether a retry follows |
| `meet_hidden`, `meet_visible` | The recorded window stops or starts showing Meet | |
| `window_followed` | The meeting's tab was moved, and the recording goes on with its new window | `window`. After a `warning` with `updateContentFilter` it is tried again twice |
| `presenting` | The user starts or stops presenting, or what goes into the video changes | `share` (`screen`; `other` for a window or a bar in an unknown language), the `display` or `window` chosen, both null for the Meet window, the number of `displays`, and `recorded` (the setting) |
| `capture_log` | The reading of the system log starts (`on`) or ends | `status` is the exit code of `log stream` when it ended on its own, `restart` whether it was started again: once for each call |
| `captured` | What the system log says that Chrome captures changes | `kind` (`window`, `display`, `none`) and `id`, `live` (captures open), `why` there is none (`stopped`, `filter_closed`, `several`, `unattributed`, `unreadable`, `lost_lines`; after `several`, `unattributed` or `unreadable` no window enters the video until the next share, and `several` stays while a capture that overlapped another is open) and `next`, a later capture without an owner: maybe the window the share was moved to. During the share of a screen `kind` has to be `display`: if it stays `none`, the wording of the system log has changed |
| `display_capture`, `display_capture_error` | The capture of the presented display or window starts, stops or fails | Why the video does or does not show what is presented. After an error the capture is tried again twice, and not at all when the user stopped it from the menu of macOS |
| `video_decision` | Every choice about a video, and the default at the end of a call | `folder`, `action` (`default_not_saved` when the recording ends, `save`, `decline`, `restore`, `cancelled_save_panel`) and `outcome` (`ok`, or `error` with `error`): what was pressed and whether `meta.json` took it |
| `mode_chosen` | A recording started | `mode` (`normal`, `discreet`), `source` (`default`, `remembered`, `toggled` with the eye) and `folder` |
| `mode_switched` | The mode changed during a recording | `from`, `to`, `via` (`switch` in the popover, `hotkey` for ⌃⌥⌘H) and `t_s` from the start of the call |
| `remember_set`, `remember_forgotten` | A meeting was remembered or forgotten | `key` (`code` or `name`), `mode`, and `via` (`popover`, `settings`, or `follow` when a switch updated a remembered meeting) |
| `marker`, `discarded`, `call_saved` | User actions and the end of a call | |
| `frames`, `voice_activity`, `whisper_wav` | After the stop | Keyframe counts, speaker bleed estimate, WAV length |
| `retention` | A sweep deleted or kept folders | |

Only changes are logged for `windows`, `audio` and `in_call`, so an idle day stays short.

## Detection does not trigger

1. Look at `windows`: does the Meet window appear with `"matches": true`? If not, the title does not match; set `titlePattern` (see [Settings](../guide/settings.md#title-pattern)).
2. Look at `audio`: is there a Chrome process with `"in": true`? If not, Chrome is not using the microphone (muted at the OS level, or another browser).
3. Look at `in_call`: `suppressed: true` means a manual stop or repeated failures; it clears 20 s after the call ends.
4. An `error` with `"where": "SCShareableContent"` means the Screen Recording permission is missing for this build.

## The notes run

Each call folder keeps `notes-run.log` with preparation, engine and verification output, appended run after run.
**Show log** opens it. `notes-run.json` holds the last run state, engine, session ID and any failure information.
Open [notes errors](../guide/notes.md#when-the-notes-fail) for the corresponding controls.

**Copy command** in the recap's **…** menu copies a manual command for the project's engine and account.
Remove meeting titles, account paths and call content before sharing log excerpts.

## Setup and updates

**Reopen setup** starts at the saved checkpoint. **Check again** refreshes tool and account checks
after you run an install or sign-in command. A local build displays the automatic update preference with
an explanation that update checks are unavailable. [Setup and permissions](../guide/install.md#first-launch)

## The spike

`spike/` holds the command-line tool used to measure detection and capture before the app existed (`spike/build.sh`, `spike/README.md`). It is not part of the SwiftPM build and is kept for reference.
