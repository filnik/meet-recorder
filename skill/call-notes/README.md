# call-notes

The Claude Code skill behind Meet Recorder's "Fai le note". The app runs it in three steps for one call folder:

1. `python3 scripts/prepare.py <call folder>` transcribes the call with whisper.cpp and writes `prepared.json`;
2. `claude -p "/call-notes <call folder>"` writes the minute, the provenance and the proposals into the project, and
   returns one JSON shaped by `notes.schema.json`;
3. `python3 scripts/verify_quotes.py --strict …` checks every quote against the transcript.

The contract between the app and the skill is `docs/contracts.md` at the root of the repository.

| File | What it is |
|---|---|
| `SKILL.md` | the instructions of the headless run |
| `references/rules.md` | the writing rules: evidence, quotes, minute, provenance, proposals, ticket plan |
| `notes.schema.json` | the structured output the app reads |
| `run.json` | model, permission mode and tool rules the app passes to `claude` |
| `run.local.json` | optional, gitignored: your own rules and commands, read on top of `run.json` |
| `scripts/prepare.py` | phase 1: transcription, coverage check, turns |
| `scripts/verify_quotes.py` | phase 3: the quote check |
| `tests/` | tests of `prepare.py` with a fake whisper-cli (no GPU, no network) and of `verify_quotes.py` |

`verify_quotes.py` is a copy of the one in a separate `meeting-notes` skill, so this folder needs nothing outside it.

## Setup

1. Install the skill where Claude Code and the app look for it, as a link to this folder:

   ```
   ln -sfn "$PWD/skill/call-notes" ~/.claude/skills/call-notes
   ls -l ~/.claude/skills/call-notes
   ```

   Run it from the root of the repository. The app reads `~/.claude/skills/call-notes/` and nothing else. If that is
   already a real folder (an older copy), move it away first: `ln` would put the link inside it, as
   `call-notes/call-notes`. The `ls -l` line must show `call-notes -> …/skill/call-notes`.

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
- `meetings_dir`, `media_dir`: where the minute and the rest go, inside the project. `run.json` lets the run write
  only under `meetings/` and `media/`: other folders need an `Edit(/<dir>/**)` allow rule in the project's
  `.claude/settings.json`.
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

The rules in `run.json` use `~`, like `Bash(python3 ~/.claude/skills/call-notes/scripts/verify_quotes.py --strict *)`.
A `Bash` rule matches the command as the model types it, so `SKILL.md` asks for the command with the `~` kept.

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
