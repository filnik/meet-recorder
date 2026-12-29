# Security policy

## Reporting a vulnerability

Report it privately through GitHub: [open a security advisory](https://github.com/filnik/meet-recorder/security/advisories/new). Please do not open a public issue, and do not attach recordings, transcripts or notes of real calls; a made-up call folder is enough to show the problem.

Include what an attacker needs (a file on disk, a crafted call title, something said in a call), the steps, and what they gain.

## Supported versions

The latest release and `main` are supported. Fixes land on `main` and ship in the next release.

## What to expect

Meet Recorder has one maintainer, who works on it in spare time.

- A first answer within 14 days, usually sooner.
- For a confirmed issue, a fix or a mitigation plan within 90 days, and credit in the advisory and the changelog unless you prefer otherwise.
- Please keep the details private until a fix is on `main` or 90 days have passed, whichever comes first.

## In scope

- **The call files on disk.** Everything under `~/Movies/Meet/`, `~/Library/Logs/MeetRecorder/` and `~/Library/Application Support/MeetRecorder/`: who can read them, files written outside those folders, path handling in folder names built from call titles, retention deleting the wrong thing.
- **The TCC permissions.** Screen & System Audio Recording, Microphone and Automation of iTerm2 are granted to the app: anything that lets another process or a crafted input use them through Meet Recorder, or capture more than the Meet window and, while the user presents it, the presented screen or window.
- **The system log.** With **Also capture the screen or window I present** on, from the moment a call is found (before the user answers the question) to the end of the call, or of the recording if that comes later, the app reads the lines of macOS's capture service (`replayd`) to know which display or window Chrome shares. It writes only IDs, counts and reasons to its own logs. A log line that makes it record something the user is not presenting is in scope.
- **The iTerm2 command.** **Copia comando**, **Apri in iTerm** and **Continua in Claude** or **Continua in Codex** build a shell command from the project path, the call folder path, the account folder and the session id. A path or id that escapes the quoting and runs its own command is in scope.
- **Headless notes.** **Fai le note** runs Claude Code with the skill’s permissions or Codex CLI with a restricted workspace. Report access beyond the configured boundaries.
- **Prompt injection from the call.** What people say in a call ends up in the transcript that the writing engine reads. A spoken or on-screen instruction that makes the notes run do something other than writing the notes (run commands, edit project files, send data somewhere) is in scope.
- **The `call-notes` skill** in `skill/call-notes/`: `prepare.py` and `verify_quotes.py` reading call folders and transcripts, and the whisper model download.

## Out of scope

- Recording people without their consent: the app does not tell the other participants, by design. That is the user's responsibility (see the README's Privacy section).
- Anything that needs an attacker who already runs code as your user or has your unlocked Mac.
- Bugs in Claude Code, Codex CLI, Sparkle, whisper.cpp, iTerm2, Chrome or macOS themselves; report those to their projects.
- Builds that are not signed with your own Developer ID: ad hoc signing is a known limit of building from source.
