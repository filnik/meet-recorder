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
| `call.mp4` | HEVC video plus two AAC mono tracks: track 1 `call` (Chrome = the other people), track 2 `mic`. The picture is the Meet window, and the presented display or window during the `presented` stretches of `meta.json` |
| `meta.json` | `{"version":1,"title":str\|null,"meet_code":str\|null,"start":ISO8601,"end":ISO8601\|null,"duration_s":num,"video":abs path\|null,"video_state":"quarantine"\|"saved"\|"deleted","delete_after":ISO8601,"not_visible":[{"start_s":num,"end_s":num}],"interrupted_at_s":num\|null,"video_declined":bool,"modes":[{"mode":"normal"\|"discreet","start_s":num}],"presented":[{"start_s":num,"end_s":num}]}`; `modes` lists the recording modes in order, each from the second of the call it began (the first at 0); `presented` lists the stretches of `call.mp4` that show the display or window the user presented instead of the Meet window; files written before either read it as `[]` |
| `levels.json` | `{"version":1,"interval_s":0.1,"call_db":[num],"mic_db":[num]}` (dBFS, -120 = silence) |
| `voice-activity.json` | `{"version":1,"bleed_gain_db":num\|null,"segments":[{"start_s":num,"end_s":num,"who":"me"\|"others"\|"both"}]}` |
| `markers.json` | `{"version":1,"markers":[{"t_s":num,"note":str\|null}]}` |
| `audio-16k.wav` | mono PCM s16le 16 kHz: call + mic gated by "me" |
| `frames/`, `sheets/`, `frames-manifest.json` | `{"video":"call.mp4","duration_s":num,"source_resolution":str\|null,"has_audio":bool,"mode":"live","tier":1,"frame_count":int,"max_frames":int,"truncated":bool,"frames":[{"file":"frames/…","t_s":int,"source"?:"display"}],"sheets":[{"file":"sheets/sheet_001.jpg","layout":"4x4","reading_order":"left-to-right, top-to-bottom","tile_size":"480x270","timestamps_s":[int]}]}`; frames of the presented display or window (**Also capture the screen or window I present**) carry `"source":"display"` |
| `notes-request.json` | written by the app when "Make notes" is pressed: `{"version":1,"questions":[str],"project_root":abs path,"account_config_dir":abs path\|null,"created":ISO8601}` |
| `transcript/` + `prepared.json` | written by `prepare.py` (below) |
| `notes.json` | written by the app: the `structured_output` of the call-notes run, after the app's own checks |
| `notes-run.json` | written by the app: `{"session_id":str,"project_root":str,"account_config_dir":str\|null,"started":ISO8601,"ended":ISO8601\|null,"state":"running"\|"done"\|"partial"\|"failed","error":str\|null,"log":abs path}` |

## The notes pipeline

The runner uses the project's engine and account. The selected engine and account are captured with the
request and reused for that run's retry and resume. The steps below describe the shared pipeline and the
Claude writing step. The [Codex pipeline](#codex-pipeline) uses the same local preparation and placement.

1. **Transcribing audio.** The app runs `python3 <skill>/scripts/prepare.py <call folder>`.
   - What it does:
     - transcribes with whisper.cpp `large-v3-turbo-q5_0` on Metal, with `--vad`;
     - checks coverage against `levels.json`; on a loop it re-runs with `-mc 0`; the minutes before the first
       speech-level frame of the call track (the lobby, before anyone else is heard) are never lost, and a call track
       that never gets there is checked in full;
     - labels turns from `voice-activity.json`.
   - What it writes:
     - `transcript/transcript.srt`, `transcript.txt` and `transcript.json`;
     - `prepared.json` with
       `{"version":1,"language":str,"coverage":{"ok":bool,"lost_minutes":[num],"rerun_mc0":bool},"turns":[{"start_s":num,"end_s":num,"who":"me"|"others"|"both"}],"markers":[...],"questions":[...],"outputs":{…}|null}`;
       `outputs` holds the project paths of the notes (`minute`, `media_dir`, `transcript_srt`, `transcript_txt`, `provenance`, `proposals`, `tickets`; the transcript copies already exist there) and, in `drafts_dir` and `drafts`, where the run writes its drafts: `<call folder>/notes-draft/` with `minute.md`, `PROVENANCE.md`, `product-updates.md`, `tickets.json`.
   - Progress on stdout, one JSON per line: `{"phase":"transcribe"|"speakers"|"done","progress":0..1,"message":str}`.
   - Errors: exit ≠ 0, with `{"error":str}` as the last line.
   - Idempotent: work already done is skipped, except that `<call folder>/notes-draft/` is emptied (the folder stays)
     at every run, so a draft of an earlier run is never placed by this one. The app empties it again before every
     model run of step 2, which "Retry minutes" starts without `prepare.py`; a retry that only checks and places
     the drafts of the last run keeps them.
2. **Writing minutes.** With Claude, the app runs `claude -p "/call-notes <call folder>"`. With Codex it runs the pipeline below.
   - Run configuration:
     - cwd = `project_root`;
     - env `CLAUDE_CONFIG_DIR` = `account_config_dir` when set;
     - env `MEET_RECORDER_CALL_FOLDER` = the real path of the call folder;
     - PATH including `/opt/homebrew/bin` and `~/.local/bin`;
     - binary found by `NotesExecutables`;
     - stdin closed.
   - Flags: `--output-format stream-json --verbose --json-schema "<contents of notes.schema.json>"`, plus model,
     permission mode and tools from the selected account skill’s `run.json`:
     `{"model":str,"permission_mode":"dontAsk","allowed_tools":[str],"disallowed_tools":[str]}`.
   - `run.local.json` next to it, optional and gitignored: its `allowed_tools` and `disallowed_tools` are added to
     those of `run.json`; its `tickets` (`board_command`, `apply_command`, `section`) are read by the skill. When it
     exists and is not valid JSON, the run fails instead of dropping its rules.
   - When the selected skill directory is a link, the app adds `Read(//<resolved folder>/**)`: Claude Code checks a
     Read against the resolved path, which `Read(~/.claude/skills/call-notes/**)` does not cover.
   - The app adds one Edit rule per run, next to the `Read` one: `Edit(//<real call folder>/notes-draft/**)` (real path,
     links resolved). So the run edits only the drafts: not `transcript/`, `meta.json`, `notes-request.json` or anything
     in the project. In the rule, `\`, `[`, `]`, `*` and `?` of the path get a backslash (`Edit(//…/\[Mobile\] Weekly/notes-draft/**)`),
     because unescaped brackets make the rule never match. It writes the drafts in `notes-draft/` and
     runs `verify_quotes.py --strict` on them. It does not place them: the sandbox of the run's Bash cannot write the
     call folder root, where `notes-placed.json` lives, and the model must not be able to forge that file.
   - The run is done when the process exits, not at the first `result` event. The last `result` event carries
     `structured_output` and `session_id`.
3. **Checking quotes and saving minutes.** The app, not the model:
   - runs `python3 <skill>/scripts/verify_quotes.py --strict <minute> <srt> <provenance> [<proposals>]`
     on the drafts in `notes-draft/` against `<call folder>/transcript/transcript.srt`. A quote mismatch, nonzero exit
     or unreadable result ends the run as `partial` with **Minutes written. Some quotes couldn’t be verified.**
     at **Checking quotes**. Nothing is placed.
   - then runs `python3 <bundled skill>/scripts/place_notes.py <call folder>` as its own child process, with
     cwd = `project_root`, `MEET_RECORDER_CALL_FOLDER` and `MEET_RECORDER_REQUIRE_PREPARED_OUTPUTS` set. A failure ends the run as `partial` with
     **Minutes written. Saving to the project failed.** and the script's reason at **Saving minutes to the project**.
     **Retry** rechecks the drafts before placement. Claude can reuse a saved answer from `.claude-answer.json`
     or, for older runs, `notes-run.log`. Codex requires the same thread ID and matching answer and draft hashes.
     If the answer or drafts are unavailable or fail verification, the app runs the engine again.
   - `place_notes.py` refuses a folder other than `MEET_RECORDER_CALL_FOLDER` (by real path) when the variable is set, and
     always refuses a folder inside a `notes-draft` folder or without the app's `meta.json` (`start` and `video_state`),
     so it can never be aimed at a folder the run wrote. It resolves `project_root` from `notes-request.json` and
     recomputes the destinations. When `prepared.json` is present or required by the app, the destinations must
     match those saved at preparation before any files are written. It then copies each draft, creates the folders, never
     overwrites a file that differs from the draft unless it placed that file earlier and nobody changed it since
     (fingerprints in `<call folder>/notes-placed.json`, written only by the script; a `placed.json` in the drafts is ignored; otherwise exit 1 and nothing is written),
     writes every file under a temporary name beside its destination first and renames them together (a failure removes the temporaries
     and writes nothing; each file gets the mode of the file it replaces, or `0666 & ~umask`), refuses any destination whose
     real path is outside the project (`..`, links), never runs git, and prints `{"files":{…},"placed":[…]}` on stdout.
     It keeps a copy of each file it replaces until the end: when a rename fails halfway, the files already replaced
     get their old content back and `notes-placed.json` (written last) is not touched.
     Hooks that deny the Edit and Write tools in a git work tree therefore do not stop the notes. Nobody commits
     (`Bash(git *)` is denied to the run).
   - writes `notes.json` (the model's answer with `status` `ok`, `files` from `place_notes.py` and `verify` from its own
     check) and `notes-run.json`. The run counts as done only when the check passed, the placement succeeded and the
     placed minute is the one planned in `prepared.json` (`outputs.minute`) with the fingerprint recorded in
     `notes-placed.json`; otherwise it ends as `partial`. The model's own `status` is only logged.

The skill never applies anything. Applying the proposals happens only when the user resumes in Claude or Codex and explicitly agrees. Claude resumes with the following context.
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
track. The UI shows the label "You" for it.

Where the files go in the project:
- the minute: `<project>/<meetings dir>/meeting-<yyyy-MM-dd-HHmm>-<slug>.md`;
- the rest: `<project>/<media dir>/<yyyy-MM-dd-HHmm>-<slug>/` (`transcript.srt`, `transcript.txt`, `PROVENANCE.md`,
  and when they exist `product-updates.md` and `tickets.json`).

The meetings dir and media dir come from the project's `.claude/config/project.json` when present; otherwise
`meetings/` and `media/`.

## Interface language
The app follows the preferred macOS language and supports English and Italian. Screenshots show the English interface with fictional call and project names.

## Codex pipeline

`notes-request.json` can add `notes_engine`, `codex_credential_store`, `codex_model` and `codex_effort`.
`notes-run.json` may include the engine, backend, a stable failure code, reset date and `local_phase`
(`verify` or `place`) for resuming an interrupted local step. Missing engine means Claude.
`codex exec --json --output-schema <notes.schema.json> --output-last-message <draft result>` emits a thread ID,
progress events and turn usage. A successful turn and locally validated result are required before the app verifies
draft quotes. For Codex this verification must succeed independently of the model’s count. A private checkpoint
binds the answer and drafts to the same thread for placement retries. `codex resume <id>` uses the recorded
`CODEX_HOME` and credential backend. The session persists for this handoff.

Codex prefers a working link at `~/.claude/skills/call-notes`, then the shared skill in
`~/Library/Application Support/MeetRecorder/skills/call-notes`, then a regular copy at the Claude path.
The Codex runner uses a temporary working directory and named macOS permission profiles. The CLI
requests a response from its provider, while tool networking is disabled in this profile.
See [Codex isolation](guide/notes.md#codex-isolation).
