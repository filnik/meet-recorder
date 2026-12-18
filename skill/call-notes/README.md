# call-notes

The Claude Code skill behind Meet Recorder's "Fai le note". The app runs it in three steps for one call folder:

1. `python3 scripts/prepare.py <call folder>` transcribes the call with whisper.cpp and writes `prepared.json`;
2. `claude -p "/call-notes <call folder>"` writes the minute, the provenance and the proposals as drafts in the call
   folder (`notes-draft/`), checks the quotes and returns one JSON shaped by `notes.schema.json`. The run edits only
   its drafts and never commits;
3. the app runs `python3 scripts/verify_quotes.py --strict …` on the drafts, then `python3 scripts/place_notes.py
   <call folder>`, which copies them into the project. The run itself cannot do this last step: the sandbox of its
   Bash does not let it write the call folder root, where `notes-placed.json` lives.

The contract between the app and the skill is `docs/contracts.md` at the root of the repository.

| File | What it is |
|---|---|
| `SKILL.md` | the instructions of the headless run |
| `references/rules.md` | the writing rules: evidence, quotes, minute, provenance, proposals, ticket plan |
| `notes.schema.json` | the structured output the app reads |
| `run.json` | model, permission mode and tool rules the app passes to `claude` |
| `run.local.json` | optional, gitignored: your own rules and commands, read on top of `run.json` |
| `scripts/prepare.py` | phase 1: transcription, coverage check, turns; empties `notes-draft/` |
| `scripts/verify_quotes.py` | the quote check, in the run and in phase 3 |
| `scripts/place_notes.py` | phase 3, run by the app: copies the drafts from the call folder into the project |
| `tests/` | tests of `prepare.py` with a fake whisper-cli (no GPU, no network), of `verify_quotes.py` and of `place_notes.py` |

`verify_quotes.py` is a copy of the one in a separate `meeting-notes` skill, so this folder needs nothing outside it.

## Setup

1. In Meet Recorder setup, choose **Copia la skill** to install the bundled copy. Claude Code and the app use
   `~/.claude/skills/call-notes/` for the default account and `$CLAUDE_CONFIG_DIR/skills/call-notes/` for a project
   with a custom account. Setup preserves existing copies and links. For a development checkout, you can link
   this folder into the relevant account’s `skills` directory.

2. Install whisper.cpp: `brew install whisper-cpp`. `prepare.py` runs `/opt/homebrew/bin/whisper-cli`.

3. The two models download themselves on the first run, into `~/.cache/whisper.cpp/models/`:
   - `ggml-large-v3-turbo-q5_0.bin` (about 550 MB), the transcription model;
   - `ggml-silero-v6.2.0.bin` (under 1 MB), the voice activity model. Without it the transcription runs without
     VAD and the provenance says so.

   To use files you already have, put them in that folder with those names.

4. `python3` 3.9 or later on the PATH: `/usr/bin/python3` is enough. The scripts use the standard library only.

Environment variables for `prepare.py`, mainly for tests:

| Variable | Default |
|---|---|
| `CALL_NOTES_WHISPER` | `/opt/homebrew/bin/whisper-cli` |
| `CALL_NOTES_MODELS_DIR` | `~/.cache/whisper.cpp/models` |
| `CALL_NOTES_VAD_URL` | the Silero model on Hugging Face (ggml-org/whisper-vad) |

## Configuration

### Per project: `.claude/config/project.json`

The notes go into the project chosen in the app. These keys are read when present:

```json
{
  "locale": "it",
  "meeting_notes": {
    "known_speakers": [{"name": "Marta", "role": "product"}],
    "meetings_dir": "meetings",
    "media_dir": "media",
    "tickets": {
      "board_command": "my-board --json",
      "apply_command": "my-board-apply",
      "playbook": "docs/tickets.md",
      "disabled": false
    }
  },
  "knowledge_base": {"root": ".", "index": "INDEX.md", "mode": "propose", "freshness_field": "last_validated"}
}
```

- `locale`: the language of the minute (English when absent).
- `known_speakers`: spelling candidates for names, never evidence of who spoke.
- `meetings_dir`, `media_dir`: where the minute and the rest go, inside the project (a folder that leaves the
  project is refused). `place_notes.py` writes there when the app runs it, so the run needs no Edit rule for them.
- `knowledge_base`: turns on the knowledge-base proposals. The run only proposes, whatever `mode` says.
- `tickets`: turns on the ticket plan. `board_command` prints the open tickets as JSON and must be read-only;
  `apply_command <plan> [--dry-run]` applies a plan, and only runs when you continue the session and say yes.
  The run may execute the board command only if a rule allows it: add `Bash(<board_command>)` to `allowed_tools`
  in `run.local.json` or to the project's `.claude/settings.json`.

### Personal: `run.local.json`

Next to `run.json`, gitignored. The app adds its `allowed_tools` and `disallowed_tools` to those of `run.json`;
`tickets` sets a board for every project, and wins over the project's commands:

```json
{
  "allowed_tools": ["Bash(/path/to/board-tasks --json)"],
  "disallowed_tools": ["Bash(/path/to/board-write *)"],
  "tickets": {
    "board_command": "/path/to/board-tasks --json",
    "apply_command": "/path/to/board-apply",
    "section": "myboard"
  }
}
```

`section` names the part of each project's config that holds `playbook` and `disabled` instead of
`meeting_notes.tickets`; the ticket plan runs only in projects that have it. An invalid `run.local.json` stops the
run, so a broken file never drops a deny rule without notice.

### Permission rules

The run edits only its drafts: the app adds `Edit(//<real call folder>/notes-draft/**)` for each run (with `\`, `[`, `]`, `*` and `?` of the path escaped by a backslash, or a folder like "[Mobile] Weekly" would never match), so the transcript, `meta.json` and `notes-request.json` (which `verify_quotes.py` and `place_notes.py` trust) stay out of its reach. `prepare.py` and the app empty `notes-draft/` before every model run. After the run, the app checks the quotes on the drafts and runs `place_notes.py`, which copies them into the
project; the run has no rule for that script. The app passes the call folder as `MEET_RECORDER_CALL_FOLDER`, and the script refuses any other folder, any folder inside a `notes-draft` folder and any without the app's `meta.json`. It writes all the files or none (temporary names first, then renames; a rename that fails halfway puts back the files already replaced, and the record is written last), never overwrites a file that differs from the draft and that it did not place itself, refuses any
destination whose real path is outside the project (`..`, links), and never runs git. A hook that blocks the Edit
and Write tools inside a git work tree therefore does not stop the notes. A rule `Write(path)` never matches in Claude
Code: `Edit(path)` covers both.

The app resolves the skill paths in the `run.json` rules against the installation it uses. `SKILL.md` uses
`${CLAUDE_SKILL_DIR}` to give Claude the matching script path in the verification command.

A `Read` is also checked against the path with links resolved, so `Read(~/.claude/skills/call-notes/**)` alone does
not let the run read the skill's own files through the link. When `~/.claude/skills/call-notes` is a link, the app
adds `Read(//<the folder it points to>/**)` by itself.

## Tests

From the root of the repository:

```
python3 -m unittest discover -s skill/call-notes/tests
```

They run on Python 3.9 (`/usr/bin/python3`) and later, with the standard library only. The synthetic call is spoken
by `say`, or is a plain tone where `say` cannot run.

## Codex CLI

The app passes the common skill body to `codex exec` with resolved skill, call and project paths. Codex can use the
same development symlink or the bundled copy installed in Meet Recorder’s Application Support. It takes its account
from `CODEX_HOME` and uses the same JSON Schema, strict quote verifier and placement script as Claude. The Codex
profile grants write access to prepared minute, provenance and KB proposal files. Tool networking, the online ticket
board, external MCP servers and connectors are disabled in headless mode. The agent records the deferred ticket plan
in the provenance and prepares it only in the resumed interactive session.
