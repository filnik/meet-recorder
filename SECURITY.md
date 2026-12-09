# Security policy

## Reporting a vulnerability

Report it privately through GitHub: [open a security advisory](https://github.com/filnik/meet-recorder/security/advisories/new). Please do not open a public issue, and do not attach recordings, transcripts or notes of real calls; a made-up call folder is enough to show the problem.

Include what an attacker needs (a file on disk, a crafted call title, something said in a call), the steps, and what they gain.

## Supported versions

There are no releases yet. Only the latest commit on `main` is supported; fixes land there.

## What to expect

Meet Recorder has one maintainer, who works on it in spare time.

- A first answer within 14 days, usually sooner.
- For a confirmed issue, a fix or a mitigation plan within 90 days, and credit in the advisory and the changelog unless you prefer otherwise.
- Please keep the details private until a fix is on `main` or 90 days have passed, whichever comes first.

## In scope

- **The call files on disk.** Everything under `~/Movies/Meet/`, `~/Library/Logs/MeetRecorder/` and `~/Library/Application Support/MeetRecorder/`: who can read them, files written outside those folders, path handling in folder names built from call titles, retention deleting the wrong thing.
- **The TCC permissions.** Screen & System Audio Recording, Microphone and Automation of iTerm2 are granted to the app: anything that lets another process or a crafted input use them through Meet Recorder, or capture more than the Meet window.
- **The iTerm2 command.** **Copia comando**, **Apri in iTerm** and **Continua in Claude** build a shell command from the project path, the call folder path, the account folder and the session id. A path or id that escapes the quoting and runs its own command is in scope.
- **The headless `claude` run.** **Fai le note** runs `claude -p` in the chosen project with the model, permission mode and tools from the skill's `run.json`, plus the user's `run.local.json`. A way to make that run use tools or touch files beyond what those allow is in scope.
- **Prompt injection from the call.** What people say in a call ends up in the transcript that Claude reads. A spoken or on-screen instruction that makes the notes run do something other than writing the notes (run commands, edit project files, send data somewhere) is in scope.
- **The `call-notes` skill** in `skill/call-notes/`: `prepare.py` and `verify_quotes.py` reading call folders and transcripts, and the whisper model download.

## Out of scope

- Recording people without their consent: the app does not tell the other participants, by design. That is the user's responsibility (see the README's Privacy section).
- Anything that needs an attacker who already runs code as your user or has your unlocked Mac.
- Bugs in Claude Code, whisper.cpp, iTerm2, Chrome or macOS themselves; report those to their projects.
- Builds that are not signed with your own Developer ID: ad hoc signing is a known limit of building from source.
