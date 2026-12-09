# Meet Recorder — contracts between the parts

Several agents build parts of Meet Recorder in parallel. This file fixes how the parts meet. Change it only through
the main session.

## Repository layout

| Path | Package / product | Owner |
|---|---|---|
| `Package.swift`, `Sources/MeetRecorderCore`, `Sources/MeetRecorder`, `Tests/MeetRecorderCoreTests`, `scripts/` | root package: core + app | phase 1, then integration |
| `ui/` | separate local SwiftPM package `MeetRecorderUI` (library), no dependency on the root package | UI agent |
| `notes/` | separate local SwiftPM package `MeetRecorderNotes` (library), no dependency on the root package | notes agent |
| `skill/call-notes/` | the headless skill (`SKILL.md`, `references/rules.md`, `run.json`, `notes.schema.json`, `scripts/prepare.py`, `scripts/verify_quotes.py`, `tests/`), installed as the link `~/.claude/skills/call-notes` | skill agent |

The integration step later adds `.package(path: "ui")` and `.package(path: "notes")` to the root package. Until then
no agent edits another part's files. In all packages: macOS 15, Swift 6, no third-party dependencies.

## The call folder (written by the core, read by everything else)
`~/Movies/Meet/<yyyy-MM-dd HHmm> <title>/`. Name rules:
- start time;
- the title from the Meet window, or else the meeting code;
- "/" and ":" become "-".

`~/Movies/Meet/latest` is a symlink to the newest folder.

| File | Shape |
|---|---|
| `call.mp4` | HEVC video plus two AAC mono tracks: track 1 `call` (Chrome = the other people), track 2 `mic` |
| `meta.json` | `{"version":1,"title":str\|null,"meet_code":str\|null,"start":ISO8601,"end":ISO8601\|null,"duration_s":num,"video":abs path\|null,"video_state":"quarantine"\|"saved"\|"deleted","delete_after":ISO8601,"not_visible":[{"start_s":num,"end_s":num}],"interrupted_at_s":num\|null,"video_declined":bool}` |
| `levels.json` | `{"version":1,"interval_s":0.1,"call_db":[num],"mic_db":[num]}` (dBFS, -120 = silence) |
| `voice-activity.json` | `{"version":1,"bleed_gain_db":num\|null,"segments":[{"start_s":num,"end_s":num,"who":"me"\|"others"\|"both"}]}` |
| `markers.json` | `{"version":1,"markers":[{"t_s":num,"note":str\|null}]}` |
| `audio-16k.wav` | mono PCM s16le 16 kHz: call + mic gated by "me" |
| `frames/`, `sheets/`, `frames-manifest.json` | `{"video":"call.mp4","duration_s":num,"source_resolution":str\|null,"has_audio":bool,"mode":"live","tier":1,"frame_count":int,"max_frames":int,"truncated":bool,"frames":[{"file":"frames/…","t_s":int,"source"?:"display"}],"sheets":[{"file":"sheets/sheet_001.jpg","layout":"4x4","reading_order":"left-to-right, top-to-bottom","tile_size":"480x270","timestamps_s":[int]}]}`; display frames from "schermo che presento" carry `"source":"display"` |
| `notes-request.json` | written by the app when "Fai le note" is pressed: `{"version":1,"questions":[str],"project_root":abs path,"account_config_dir":abs path\|null,"created":ISO8601}` |
| `transcript/` + `prepared.json` | written by `prepare.py` (below) |
| `notes.json` | written by the app: the `structured_output` of the call-notes run, after the app's own checks |
| `notes-run.json` | written by the app: `{"session_id":str,"project_root":str,"account_config_dir":str\|null,"started":ISO8601,"ended":ISO8601\|null,"state":"running"\|"done"\|"partial"\|"failed","error":str\|null,"log":abs path}` |

## The notes pipeline
1. **Trascrivo.** The app runs `python3 ~/.claude/skills/call-notes/scripts/prepare.py <call folder>`.
   - What it does:
     - transcribes with whisper.cpp `large-v3-turbo-q5_0` on Metal, with `--vad`;
     - checks coverage against `levels.json`; on a loop it re-runs with `-mc 0`;
     - labels turns from `voice-activity.json`.
   - What it writes:
     - `transcript/transcript.srt`, `transcript.txt` and `transcript.json`;
     - `prepared.json` with
       `{"version":1,"language":str,"coverage":{"ok":bool,"lost_minutes":[num],"rerun_mc0":bool},"turns":[{"start_s":num,"end_s":num,"who":"me"|"others"|"both"}],"markers":[...],"questions":[...]}`.
   - Progress on stdout, one JSON per line: `{"phase":"transcribe"|"speakers"|"done","progress":0..1,"message":str}`.
   - Errors: exit ≠ 0, with `{"error":str}` as the last line.
   - Idempotent: work already done is skipped.
2. **Scrivo le note.** The app runs `claude -p "/call-notes <call folder>"`.
   - Run configuration:
     - cwd = `project_root`;
     - env `CLAUDE_CONFIG_DIR` = `account_config_dir` when set;
     - PATH including `/opt/homebrew/bin` and `~/.local/bin`;
     - binary `~/.local/bin/claude`;
     - stdin closed.
   - Flags: `--output-format stream-json --verbose --json-schema "<contents of notes.schema.json>"`, plus model,
     permission mode and tools from `~/.claude/skills/call-notes/run.json`:
     `{"model":str,"permission_mode":"dontAsk","allowed_tools":[str],"disallowed_tools":[str]}`.
   - `run.local.json` next to it, optional and gitignored: its `allowed_tools` and `disallowed_tools` are added to
     those of `run.json`; its `tickets` (`board_command`, `apply_command`, `section`) are read by the skill. When it
     exists and is not valid JSON, the run fails instead of dropping its rules.
   - When `~/.claude/skills/call-notes` is a link, the app adds `Read(//<resolved folder>/**)`: Claude Code checks a
     Read against the resolved path, which `Read(~/.claude/skills/call-notes/**)` does not cover.
   - The run is done when the process exits, not at the first `result` event. The last `result` event carries
     `structured_output` and `session_id`.
3. **Controllo.** The app runs
   `python3 ~/.claude/skills/call-notes/scripts/verify_quotes.py --strict <minute> <srt> <provenance> [<proposals>]`
   on the files named in `files`. It then writes `notes.json` and `notes-run.json`.

The skill never applies anything. Applying the proposals happens only in "Continua in Claude":
- cwd = `project_root`;
- `CLAUDE_CONFIG_DIR` as above;
- `claude --resume <session_id>` in a new iTerm tab (a new window when none is open), opened with AppleScript
  through `osascript`, the command passed as an argument.

## notes.schema.json (the `structured_output`)
Every object has `additionalProperties:false`. Nullable fields use `["<type>","null"]`. No min/max constraints.

```
version: 1
status: "ok" | "partial"
call: {title: str|null, start: str, duration_s: num}
answers: [{question: str, answer: str, kind: "decision"|"proposal"|"question"|"opinion"|"not_said"|"unclear",
           quotes: [{text: str, at_s: num, speaker: str}]}]
summary: [str]
decisions: [{text: str, at_s: num|null, speaker: str|null}]
actions: [{text: str, owner: str|null, at_s: num|null}]
open_questions: [{text: str, at_s: num|null}]
speakers: [{label: str, name: str|null, is_me: bool, talk_s: num, evidence: str|null}]
turns: [{speaker: str, start_s: num, end_s: num}]
kb_proposals: [{impact: "contradicts"|"new"|"enriches", target: str, change: str, quote_at_s: num|null}]
tickets: {create: int, update: int, comment: int,
          items: [{op: "create"|"update"|"comment", title: str, task_id: str|null}]}
files: {minute: str, transcript_srt: str, transcript_txt: str, provenance: str, proposals: str|null, tickets: str|null}
coverage: {ok: bool, lost_minutes: [num], note: str|null}
verify: {passed: int, failed: int}
ambiguities: int
```

Speakers without evidence for a name are labelled `Speaker N`. `is_me` comes from `me` turns: the microphone
track. The UI shows the label "Tu" for it.

Where the files go in the project:
- the minute: `<project>/<meetings dir>/meeting-<yyyy-MM-dd-HHmm>-<slug>.md`;
- the rest: `<project>/<media dir>/<yyyy-MM-dd-HHmm>-<slug>/` (`transcript.srt`, `transcript.txt`, `PROVENANCE.md`,
  and when they exist `product-updates.md` and `tickets.json`).

The meetings dir and media dir come from the project's `.claude/config/project.json` when present; otherwise
`meetings/` and `media/`.

## Copy
Italian UI. Project names in screenshots and fixtures are the fake ones (helios-product, fieldnote-crm, Orbit Daily).
