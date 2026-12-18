# Meeting notes

Meet Recorder can turn a recorded call into meeting notes by running Claude Code or Codex CLI headless for the project you choose. This is optional: recording works without any of it.

## What you need first

Without these, **Fai le note** starts and then fails.

| Tool | Where the app looks for it | Used for |
|---|---|---|
| Claude Code or Codex CLI, logged in | The executable for the selected engine | Writing the minute |
| The `call-notes` skill, from this repository | `~/.claude/skills/call-notes/`: `scripts/prepare.py`, `scripts/verify_quotes.py`, `notes.schema.json`, `run.json` | Transcription, speakers, the shape of the notes, the model and tools of the run, checking every quote against the transcript |
| whisper.cpp's `whisper-cli`, with the `large-v3-turbo-q5_0` model and the Silero VAD model | `/opt/homebrew/bin/whisper-cli`, with models in `~/.cache/whisper.cpp/models` | Transcription on your Mac |
| `python3` | `PATH`, with `/opt/homebrew/bin` and `~/.local/bin` put first | Running `prepare.py` and `verify_quotes.py` |
| iTerm2 (optional) | Controlled through AppleScript | **Continua in Claude** and **Apri in iTerm** |

### Install the skill

The skill lives in `skill/call-notes/` in this repository. Link it into your Claude Code skills, from the repository folder, and install whisper.cpp:

```sh
mkdir -p ~/.claude/skills
ln -sfn "$(pwd)/skill/call-notes" ~/.claude/skills/call-notes
ls -l ~/.claude/skills/call-notes
brew install whisper-cpp
```

If `~/.claude/skills/call-notes` is already a real folder (an older copy of the skill), move it away first: `ln` would put the link inside it, as `call-notes/call-notes`. The `ls -l` line must show `call-notes -> …/skill/call-notes`.

With a link, `git pull` updates the skill together with the app. **Prepara le note** checks the default Claude Code and Codex accounts and downloads the default transcription model and the smaller voice detection model. Select the account for each project in **Progetti**. Any sign-in instructions appear once per account below the project list. If the models are still missing, the first notes run fetches them from `huggingface.co` and takes longer. Other paths, options and the skill's tests are in the [skill's README](../../skill/call-notes/README.md).

Your own rules and commands for the notes go in `skill/call-notes/run.local.json`. Git ignores it, so it stays out of commits and survives a pull; its format is in the skill's README.

The skill is always read from `~/.claude/skills/`, whatever account a project uses. If `verify_quotes.py` gives no result, the app keeps the count the skill reported.

## Add a project

Notes use the engine and account configured for the project. Open **Impostazioni…** → **Progetti** (Projects), click **+**, choose the folder, and choose **Motore** and **Account**. See [Settings](settings.md#projects).

## Make the notes

In the recap of a call:

1. In **Note**, pick the project. The picker shows the project name and the account, for example `my-project  claude-work`.
2. Optionally type what you want to know in **Cosa vuoi sapere da questa call?** (What do you want to know from this call?), one question per line.
3. Click **Fai le note** (Make the notes).

The button is disabled while no project is set up. The **…** button next to it offers:

- **Copia comando** (Copy command): copies the command that runs the same notes by hand in a terminal;
- **Apri in iTerm** (Open in iTerm): runs that command in a new iTerm2 tab. Without iTerm2 the row says **iTerm non è disponibile. Copia il comando e incollalo in un terminale.**

## While the notes run

The recap shows five steps:

1. **Trascrivo l'audio** (Transcribing the audio): `prepare.py` transcribes `audio-16k.wav` with whisper.cpp.
2. **Riconosco chi parla** (Recognising who speaks): turns are labelled from the "me" and "others" voice activity.
3. **Scrivo la minuta** (Writing the minute): `claude -p` or `codex exec` uses the shared `call-notes` instructions and returns structured output.
4. **Verifico le citazioni** (Checking the quotes): the app runs `verify_quotes.py --strict` on the drafts in `notes-draft/`, against the call's transcript.
5. **Metto la minuta nel progetto** (Putting the minute in the project): the app runs `place_notes.py`, which copies the drafts into the project.

The footer shows the time so far and "di solito 10–20 min per un'ora di call" (usually 10–20 minutes for an hour of call). A line at the top of the popover shows the same progress. **Interrompi** (Stop) stops the run.

You can close the popover. When the notes are ready, a notification says **Note pronte** with the call's name and the counts of decisions, actions and proposals, and the notes window opens.

## When the notes fail

Each error has **Mostra log** (Show log), which opens `notes-run.log` in the call folder.

| Message | Cause | What to click |
|---|---|---|
| **Claude Code non trovato** | `~/.local/bin/claude` is missing, or the account is not logged in. | **Apri in iTerm**, then install or log in in that tab, where the notes run. |
| **Limite di Claude raggiunto, riprova …** | The account hit its usage limit; the reset time when known. | **Riprova**, after the reset, or **Apri in iTerm**. |
| **Trascrizione pronta, la minuta non è riuscita.** | The transcript is done; the Claude run failed, its answer did not match the schema, or it left no minute or provenance draft. | **Riprova la minuta** or **Apri trascrizione**. When the last run left an answer and drafts that pass the check, only steps 4 and 5 run again; otherwise steps 3 to 5. |
| **Minuta scritta, ma le citazioni non tornano.** | The app's check found quotes in the drafts that are not in the transcript; the detail says how many. Nothing was put in the project. | **Riprova la minuta** (steps 3 to 5) or **Apri trascrizione**. |
| **Minuta scritta, non ancora nel progetto.** | The drafts passed the check, but `place_notes.py` could not copy them; the detail says why, for example a file in the project that differs from the draft and was changed after the last copy. Nothing in the project changed. | Fix the cause, then **Riprova**: only step 5 runs again, on the same drafts, without a new Claude run. |
| **La trascrizione non è riuscita.** | `prepare.py` failed; the detail is its error. | **Riprova**. |
| **Cartella del progetto non trovata** | The project folder was moved or deleted. | Fix the project in **Impostazioni…**, then **Rifai le note**. |
| **Note interrotte durante «…».** | The run was stopped (**Interrompi**, or the app quit). | **Rifai le note**. |

## The notes window

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/notes-dark.png">
  <img alt="The notes window: title and date, Note and Trascrizione tabs, the Continua in Claude button, a strip of keyframes over a coloured speaker timeline with mark flags, then the answers to your questions, summary, decisions, actions, open questions, speakers, proposals and files" src="../images/notes-light.png" width="450">
</picture>

The window opens when the notes are ready, from the **Note pronte** notification, or from **Ultimi 7 giorni**.

- **Header:** the call's title, **Note della call** with the day and length, the **Note** and **Trascrizione** tabs, and **Continua in Claude**.
- **Timeline:** keyframes along the call, a bar coloured by who was speaking, and a flag for each mark. Click a moment to play the video from there; when the video is gone it says **Video non disponibile**. The video stays above both tabs, and it pauses when you close the window or send it to the Dock; reopening the window does not start it again.
- **Le tue domande** (Your questions): each answer with its quote, speaker and time.
- **In breve** (In short), **Decisioni**, **Azioni** (with the owner, or **Senza responsabile**), **Domande aperte** (Open questions).
- **Chi ha parlato** (Who spoke), with minutes each. "Tu" is the microphone; the others have a name only if it was said in the call, otherwise **Speaker N**.
- **Proposte** (Proposals): changes the skill suggests for the project's documents, and tickets to create, update or comment. They are only shown here.
- **File:** the project, the minute, the transcript and the provenance file.
- **Footer:** **Mostra nel Finder**, **Copia riassunto** (Copy summary: title, summary, decisions, actions and open questions with their times), **Apri minuta** (Open minute).

The **Trascrizione** tab shows the transcript with **Cerca nella trascrizione** (Search the transcript).

### Continua in Claude or Codex

**Continua in Claude** (Continue in Claude) resumes the same Claude session (`claude --resume <session id>`) in a new iTerm2 tab, in the project and with its account. **Continua in Codex** runs `codex resume <session ID>` with the run’s account and credential storage. Codex drafts KB proposals offline and defers the online ticket board and plan until this interactive step. Both engines show their proposed changes and wait for your explicit approval before applying them. Without iTerm2 the command is copied to the clipboard and the window says **Comando copiato**.

## Where the notes are written

The Claude run can only edit its drafts in the call folder (`notes-draft/`, by a rule the app adds for each run; the folder is emptied at the start of every run): it writes the minute and the other files as drafts in `notes-draft/` and checks the quotes. When it is over, the app checks the quotes on the drafts again and then runs `scripts/place_notes.py` itself, which copies them into the project. The script accepts only the call folder of the run, and writes all the files or none: when a copy fails halfway, the files already replaced get their old content back and `notes-placed.json` stays as it was. Nobody commits. A hook that blocks the Edit and Write tools in a git work tree therefore does not stop the notes. `place_notes.py` never overwrites a file that differs from the draft and that it did not write itself (the step fails with **Minuta scritta, non ancora nel progetto.** and names the file), and it refuses any path outside the project. A run whose minute `place_notes.py` did not record ends as partial with the same message.

In the project:

- the minute: `meetings/meeting-<yyyy-MM-dd-HHmm>-<slug>.md`;
- the rest: `media/<yyyy-MM-dd-HHmm>-<slug>/` with `transcript.srt`, `transcript.txt`, `PROVENANCE.md`, and when they exist `product-updates.md` and `tickets.json`.

A project can use other folders through its `.claude/config/project.json`. In the call folder the app keeps `notes-request.json`, `notes.json`, `notes-run.json` and `notes-run.log` (see [Files and folders](files.md)).

### Codex isolation

The Codex path uses the named macOS permission profiles in Codex CLI 0.178.0. The CLI starts in a temporary workspace,
reads the project and call, and can write only the minute, provenance and KB proposal draft files. Tool networking,
web search, MCP, connectors and approvals are disabled. The CLI still uses the network to reach OpenAI. The app requires
a successful local quote check before placement. When system-managed Codex configuration is present, the app cannot
confirm these boundaries and stops the Codex run. A blank model follows the CLI’s account catalog default, so the app
can use the account’s supported default as Codex updates its catalog.
