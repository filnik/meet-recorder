# Meeting notes

Meet Recorder can turn a recorded call into meeting notes by running Claude Code or Codex CLI headless for the project you choose. This is optional: recording works without any of it.

## What you need first

| Tool | Purpose |
|---|---|
| Claude Code or Codex CLI 0.178.0 or later, signed in | Writes the minute using the engine chosen for the project |
| Bundled `call-notes` skill | Defines the notes workflow and output schema and provides the local preparation, verification and placement scripts |
| whisper.cpp's `whisper-cli` | Transcribes on your Mac using the `large-v3-turbo-q5_0` model. A smaller Silero model helps detect speech when available |
| Python 3.9 or later | Runs the local scripts |
| iTerm2 (optional) | Opens a notes command or resumes a session in a new tab |

### Install the skill

Open [setup](install.md#first-launch) and select **Set up notes**. Run the offered commands to install
missing tools or sign in. The default models are downloaded to `~/.cache/whisper.cpp/models/`.
Local preparation can also fetch a missing model on demand.

In **Projects**, select each engine and account and click **Copy skill** for missing copies.
For Claude, setup copies into the selected account's `skills/call-notes` directory. Codex first checks
for a working link at `~/.claude/skills/call-notes`, then the shared copy in
`~/Library/Application Support/MeetRecorder/skills/call-notes`, then a regular copy in `~/.claude/skills/call-notes`.
Setup preserves existing copies and links.
See the [skill's README](../../skill/call-notes/README.md) for a development symlink, model overrides
and `run.local.json` options.

## Add a project

Notes use the engine and account configured for the project. Open **Settings…** → **Projects**, click **+**, choose the folder, and choose **Engine** and **Account**. See [Settings](settings.md#projects).

## Make the notes

In the recap of a call:

1. In **Notes**, pick the project. The picker shows the project name and the account, for example `sample-project  claude-demo`.
2. Optionally type what you want to know in **What do you want to know from this call?**, one question per line.
3. Click **Make notes**.

The button is disabled while no project is set up. The recap also offers **Open notes** and **Transcript** when those results are available. The **…** button next to it offers:

- **Copy command**: copies the full command shown in abbreviated form in the menu;
- **Open in iTerm**: runs that command in a new iTerm2 tab. Without iTerm2 the row says **iTerm is unavailable. Copy the command and paste it into a terminal.**

For a Codex project, start with **Make notes**. A terminal command is available once the call
has a valid preparation and the draft files exist, while no notes run is active for that call.
The command runs `codex exec` with readable terminal output. It uses the questions saved during
preparation and lets Codex write only those drafts, with tool network access disabled. **Make notes** runs the full workflow, including verification and placement.

## While the notes run

The recap shows five steps:

1. **Transcribing audio**: `prepare.py` transcribes `audio-16k.wav` with whisper.cpp.
2. **Identifying speakers**: turns are labelled from the "me" and "others" voice activity.
3. **Writing minutes**: `claude -p` or `codex exec` uses the shared `call-notes` instructions and returns structured output.
4. **Checking quotes**: the app runs `verify_quotes.py --strict` on the drafts in `notes-draft/`, against the call's transcript.
5. **Saving minutes to the project**: the app runs `place_notes.py`, which copies the drafts into the project.

The footer shows the time so far and "usually 10–20 min for an hour-long call". A line at the top of the **Now** tab shows the same progress. **Stop** stops the run.

You can close the popover. When the notes are ready, a notification says **Notes ready** with the call's name and the counts of decisions, actions and proposals, and the notes window opens.

## When the notes fail

**Show log** opens `notes-run.log` in the call folder when a run has started.

| Message | Cause | What to click |
|---|---|---|
| **Claude Code not found** | Claude Code is missing or the account is not signed in. | **Open in iTerm** to fix the installation or sign-in, then run notes again. |
| **Notes are already being written for this call.** | Another run holds the call folder, for example in a terminal. | When that run finishes, click **Retry**. |
| **Codex CLI not found** | Codex is missing. | Install it in **Set up notes**, then try again. |
| **Codex sign-in required** | The selected account needs sign-in. | **Sign in in iTerm**, then try again. |
| **Codex isolation unavailable** | The app could not confirm the restrictions needed for the headless run. | Check the log and the [Codex requirements](#codex-isolation). |
| **Claude limit reached** or **Codex limit reached** | The account hit its usage limit; the reset time when known. | **Retry** after the reset, or **Open in iTerm** when the terminal command is available. |
| **Transcript ready. Minutes couldn’t be written.** | The transcript is done; the notes engine failed, its answer did not match the schema, or it left no minute or provenance draft. | **Retry minutes** or **Open transcript**. The app repeats steps 4 and 5 if it can reuse the saved answer and verify the drafts. Otherwise it repeats steps 3 to 5. |
| **Minutes written. Some quotes couldn’t be verified.** | Some quotes did not match the transcript, or the check itself failed. The detail gives a count when available. Nothing was put in the project. | **Retry minutes** (steps 3 to 5) or **Open transcript**. |
| **Minutes written. Saving to the project failed.** | The drafts passed the check, but `place_notes.py` could not copy them; the detail says why, for example a file in the project that differs from the draft and was changed after the last copy. Nothing in the project changed. | Fix the cause, then click **Retry**. The app rechecks the drafts before copying them. If project destinations changed, restore the original paths or start a fresh run to prepare the new destinations. Missing results, changed Codex drafts or a failed check can trigger a new engine run. |
| **Transcription failed.** | `prepare.py` failed; the detail is its error. | **Retry**. |
| **Project folder not found** | The project folder was moved or deleted. | Fix the project in **Settings…**, then **Make notes again**. |
| **Notes interrupted during “…”.** | The run was stopped (**Stop**, or the app quit). | **Make notes again**. |

## The notes window

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/notes-dark.png">
  <img alt="The full Foldfin pilot notes window, with both questions, a thumbnail timeline, timestamped quotes, decisions, action owners, an open question, speaking times and output files" src="../images/notes-light.png" width="720">
</picture>

The window opens when the notes are ready, from the **Notes ready** notification, or with **Open notes** in the recap of a call in **Recordings**.

- **Header:** the call's title, **Call notes** with the day and length, the **Notes** and **Transcript** tabs, and **Continue in Claude** or **Continue in Codex** when a session can be resumed.
- **Timeline:** keyframes along the call, a bar coloured by who was speaking, and a flag for each mark. Click a moment to play the video from there; when the video is gone it says **Video unavailable**. The video stays above both tabs, and it pauses when you close the window or send it to the Dock; reopening the window does not start it again.
- **Your questions**: each answer with its quote, speaker and time.
- **Summary**, **Decisions**, **Actions**, **Open questions**.
- **Speakers**, with minutes each. "You" is the microphone; the others have a name only if it was said in the call, otherwise **Speaker N**.
- **Proposals**: changes the skill suggests for the project's documents, and tickets to create, update or comment. They are only shown here.
- **Files:** the project, the minute, the transcript and the provenance file.
- **Footer:** **Show in Finder**, **Copy summary** (title, summary, decisions, actions and open questions with their times), **Open minutes**.

The **Transcript** tab highlights matches for **Search transcript**.
When the video is available, click a timestamp to play from that line.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/notes-transcript-dark.png">
  <img alt="Searching the Foldfin transcript for 48 hours highlights Ada Quillfen’s line at 9:12" src="../images/notes-transcript-light.png" width="720">
</picture>

### Continue in Claude or Codex

**Continue in Claude** resumes the same Claude session (`claude --resume <session id>`) in a new iTerm2 tab, in the project and with its account. **Continue in Codex** runs `codex resume <session ID>` with the run’s account and credential storage. Codex drafts KB proposals offline and defers the online ticket board and plan until this interactive step. Both engines show their proposed changes and wait for your explicit approval before applying them. Without iTerm2 the command is copied to the clipboard and the window says **Command copied**.

## Where the notes are written

The headless writing step puts its drafts in the call folder (`notes-draft/`, by a rule the app adds for each run; a fresh writing run clears the draft folder): it writes the minute and the other files as drafts in `notes-draft/` and checks the quotes. When it is over, the app checks the quotes on the drafts again and then runs `scripts/place_notes.py` itself, which copies them into the project. The script accepts only the call folder of the run, and writes all the files or none: when a copy fails halfway, the files already replaced get their old content back and `notes-placed.json` stays as it was. Nobody commits. A hook that blocks the Edit and Write tools in a git work tree therefore does not stop the notes. `place_notes.py` never overwrites a file that differs from the draft and that it did not write itself (the step fails with **Minutes written. Saving to the project failed.** and names the file), and it refuses any path outside the project. A run whose minute `place_notes.py` did not record ends as partial with the same message.

In the project:

- the minute: `meetings/meeting-<yyyy-MM-dd-HHmm>-<slug>.md`;
- the rest: `media/<yyyy-MM-dd-HHmm>-<slug>/` with `transcript.srt`, `transcript.txt`, `PROVENANCE.md`, and when they exist `product-updates.md` and `tickets.json`.

A project can use other folders through its `.claude/config/project.json`. In the call folder the app keeps `notes-request.json`, `notes.json`, `notes-run.json` and `notes-run.log` (see [Files and folders](files.md)).

### Codex isolation

The Codex path uses the named macOS permission profiles in Codex CLI 0.178.0 or later. The CLI starts in a temporary workspace,
reads the project and call, and can write only the minute, provenance and KB proposal draft files. Tool networking,
web search, MCP, connectors and approvals are disabled. The CLI still uses the network to reach OpenAI. The app requires
a successful local quote check before placement. When system-managed Codex configuration is present, the app cannot
confirm these boundaries and stops the Codex run. A blank model follows the CLI’s account catalog default, so the app
can use the account’s supported default as Codex updates its catalog.

See [Privacy](privacy.md) for the call context that goes to each provider.
