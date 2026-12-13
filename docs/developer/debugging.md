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
| `ask`, `ask_answered`, `ask_withdrawn` | **Chiedi ogni volta**: a call found, the answer (`record`), the call ended without **Registra** | Whether a missing recording was declined or never answered |
| `start_failed`, `rec_error`, `error` | Something failed | The error and whether a retry follows |
| `meet_hidden`, `meet_visible` | The recorded window stops or starts showing Meet | |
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

Each call folder keeps `notes-run.log`: every line of `prepare.py`, `claude` and `verify_quotes.py`, appended run after run, with a header line per run. **Mostra log** in the app opens it. `notes-run.json` holds the state of the last run, its session id and its error message.

To run the same notes by hand, use **Copia comando** in the recap's **…** menu; it prints the `cd … && CLAUDE_CONFIG_DIR=… ~/.local/bin/claude '/call-notes <folder>'` line for the chosen project.

## The spike

`spike/` holds the command-line tool used to measure detection and capture before the app existed (`spike/build.sh`, `spike/README.md`). It is not part of the SwiftPM build and is kept for reference.
