# Changelog

All notable changes to Meet Recorder are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions will follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html) once the first release is out.

## [Unreleased]

### Added

- Menu bar app that notices when you join a Google Meet call in Chrome, records it and, a few seconds after you leave, asks whether to stop.
- Video of the Meet window only, in HEVC, with two audio tracks: the call and your microphone.
- Floating pill with the time, both levels, marks (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>) and stop; optional keyframes of the screen you present (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>).
- Per-call working files: keyframes, contact sheets, levels, who spoke when and a 16 kHz WAV for transcription.
- End-of-call recap: save the video, or leave it in quarantine for 7 days.
- Meeting notes through Claude Code run headless in the project you pick, and a notes window with timeline, decisions, actions and transcript.
- The `call-notes` Claude Code skill, in `skill/call-notes/`.
- MIT license, security policy, contributing guide, issue forms and CI.
- **Pannello durante la registrazione** in Settings, off by default: the pill (time, levels, **Segna**) appears on screen during a recording only when it is on. The question **Call rilevata** always appears on screen, whatever the setting. The pill and the question have a × that hides them for the rest of the call, and the popover has **Mostra pannello** to bring them back. With the pill off, the mark shortcut still works (without the note field).
- While a call waits for **Registra** or **Non registrare**, the menu bar icon has its own mark (a plus in an outlined circle), so the question is visible even with notifications off.
- The recap video row has **Salva…** (the save dialog, which opens in the last folder where a save succeeded) and **Non salvare**, and the choice can change while the call folder exists: **Non salvare** on a saved video moves it back into the call folder as `call.mp4` and returns it to quarantine. A call in **Ultimi 7 giorni** comes back as a recap row with its video actions.
- `skill/call-notes/scripts/place_notes.py`: the notes run now edits only files in the call folder and this script copies them into the project, so a hook that blocks the Edit and Write tools in git work trees does not stop the run.
- **La call sembra finita**: 8 seconds out of the call while recording, the app no longer stops on its own but asks on a floating panel, with **Chiudo la registrazione tra 10 s** counting down, **Chiudi ora** and **Continua a registrare**. With no answer it closes as a normal end. **Continua a registrare** does not bring the question back until the call returns and ends again, or 30 more minutes pass with no call. Every question and answer is logged (`end_ask`, `end_answered`, `end_timeout`, `end_withdrawn`).
- **Chiudi da sola dopo 10 secondi** in Settings, on by default. Off, the end question waits for an answer, and a recording with no call and no answer stops after 30 minutes.
- The notes have a fifth step, **Metto la minuta nel progetto**, and each failure shows on the step that failed, with its own card: **Minuta scritta, ma le citazioni non tornano.** (with the count) and **Riprova la minuta**, or **Minuta scritta, non ancora nel progetto.** (with the reason) and **Riprova**.
- With **Chiedi ogni volta** the question comes about 1 second after the call is found instead of 5 (**Automatico** still waits 5 seconds), and a pending call is decided again between two readings of the window list without reading it more often.
- After **Registra**, with **Pannello durante la registrazione** off, the question panel turns into a confirmation for 3 seconds (red dot, **Registrazione avviata**, running time), or shows why the recording did not start, so the recording no longer looks like a crash.
- Asks before recording: when a Meet call is found, a notification, the popover and a floating panel ask **Registra** or **Non registrare**, and nothing is captured before **Registra**. **Avvio della registrazione** in Settings switches to **Automatico**, the previous behaviour.

### Changed

- The menu bar icon is a minus in a circle while the app waits for Meet and a plus cut out of a filled disc, with the running time, while it records, instead of the ring and dot of screen recorders; saving shows a small minus inside the spinning arc.
- The app, not the Claude run, puts the notes in the project: after the run it checks the quotes on the drafts and runs `place_notes.py` itself, with `MEET_RECORDER_CALL_FOLDER` set. `run.json` no longer allows the script, and `SKILL.md` no longer runs it.
- `SKILL.md` tells the run that it has no search tool: it finds documents through the knowledge base's index and opens them with Read, never with `grep`, `find`, `ls` or `cat` in Bash.

### Fixed

- The notes never reached the project: the sandbox of the run's Bash may not write the call folder root, so `place_notes.py` failed on `notes-placed.json`. The app now runs the script itself. **Riprova** after a failed placement copies the same drafts without a new Claude run, and **Riprova la minuta** on a run that failed this way before this version does the same, as long as its answer is in `notes-run.log` and its drafts pass the check.
- A placement that failed was shown on **Verifico le citazioni**, as **Trascrizione pronta, la minuta non è riuscita.**
- `place_notes.py` could leave some files replaced when a rename failed halfway; it now puts back the old ones, keeps `notes-placed.json` as it was, and a call folder that cannot take the record leaves the project untouched.
- The silence before anyone else is heard (the lobby) counted as lost transcription and made the notes partial. Minutes before the first speech on the call track are no longer lost; a call track that stays silent is checked in full.
- Closing the Meet window after leaving the call ended the recording as **Registrazione interrotta**. When the app had already seen the call over, or no Meet call is left, it is now a normal end without a warning (logged as `capture_ended`); a window that closes during the call still shows the warning and starts a new recording.
- **Mostra log** broke over two lines in the narrow notes failure card; it stays on one line, and the buttons move to their own row when there is no room.

- Clicking the thumbnail of a recap opens a Quick Look preview of the call's video (where it was saved, else in the call folder) in front of the popover; it is not clickable once the file is gone.
- The save panel of **Salva…** and the preview open above the popover instead of partly behind it, centred on its screen and out of its way.
- Every video choice (`save`, `decline`, `restore`, `cancelled_save_panel`, `closed_without_choice`) is logged as `video_decision` with its outcome. **Non salvare** is read back from `meta.json` before the row says **Non salvato**: a write that fails now shows the error with **Riprova** instead of a choice that is lost at the next launch.
- A notes run could place drafts left by an earlier run, or be aimed at another folder: `notes-draft/` is emptied at the start of every run, the app tells `place_notes.py` which call folder the run belongs to (`MEET_RECORDER_CALL_FOLDER`), and the script refuses any other folder, anything inside a `notes-draft/` folder and anything without the app's `meta.json`.
- `place_notes.py` writes every file under a temporary name first and renames them together, so a failure halfway leaves the project as it was; the files get the mode of the file they replace, or the usual one for a new file.
- The Edit rule of the run escapes `[`, `]`, `*`, `?` and `\` in the call folder's name: a call called "[Mobile] Weekly" no longer has every draft write denied.
- A run whose minute is not the one `place_notes.py` recorded (path and fingerprint) ends as partial with **Minuta scritta, non ancora nel progetto.** instead of **Note pronte**. The model's own `partial` is only logged: the app decides on the drafts and its own quote check.
- The recap row stays after the notes are done, so the video choice can still change; it goes away when you close it or when its folder is deleted. The menu bar number counts only videos still undecided.
- **Non salvare** on a saved video no longer freezes the popover on a slow disk (it moves the file in the background with a progress bar), and a failure of it, or of a second **Salva…**, leaves the row in a state that says what failed: **Riprova** repeats the restore, and a saved video stays shown as saved with the error.
- Saving onto the same file spelled differently (another case) no longer deletes it, and an existing destination is replaced only after the new copy has arrived.
- **Salva…** remembers its folder only after the move succeeded, and holds the popover open only while the dialog is in front (several holds are counted).
- A second call that starts within 20 seconds of an unanswered one is asked about on its own, instead of inheriting the old question or its **Non registrare**.
- **Non salvare** and **Chiudi** on an old call never set a deletion date sooner than a day away.
- **Salva…** closed the popover and no save panel appeared, or it stayed behind other windows. The popover is now held open while the panel opens, the app is activated first and the panel is brought to the front; saving never closes the recap by itself.
- The notes window crashed (SIGABRT in `_AVKit_SwiftUI`) when it laid out the video player. It now uses AVKit's AppKit `AVPlayerView`.
- After **Non salvare** the recap row shows **Non salvato: si cancella il …** with the delete date in place of the two buttons, instead of only a slightly darker button.

- Stop and "Ferma e scarta" pressed while a recording is starting are no longer lost.
- A capture failure during the start ends the recording instead of leaving it shown as recording.
- Stopping and quitting no longer hang on a screen capture that does not answer.
- Quitting while a recording is starting closes it properly.
- Quitting during a recording takes down the "Registrazione avviata" notification.
- After a notes run failed on a missing project folder or on Claude, "Rifai le note" (in the recap row or the notes window) and a relaunch go back to the project choice, so the notes run with the current settings.
- A failed notes run restored after a relaunch shows the project path and the usage limit's reset time again.
- Quitting during the download of the voice activity model no longer leaves whisper-cli running.
- The quote check reads accented words: accurate quotes with accents pass, and quotes that differ in an accented word fail.
- "Copia comando" copies nothing while there is no project.

[Unreleased]: https://github.com/filnik/meet-recorder/commits/main
