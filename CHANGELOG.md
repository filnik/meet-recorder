# Changelog

All notable changes to Meet Recorder are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

## 0.1.4 - 2026-12-29

### Changed

- Installing an update while a recording is in progress asks for confirmation first, because the restart ends the recording. **Keep recording** leaves the update ready: choose **Check for updates…** again to install it.
- When the app quits during a recording, the menu bar icon shows that it is being saved until the app closes.

### Fixed

- A call that ends because the app quits or updates opens its recap in **Now** after the relaunch, like any other call that ended today. It was only a row in **Recordings**.
- A question written and not sent is kept across a relaunch also for a call older than 7 days.
- **Minimize** closes a recap in both tabs.
- A recording that is starting is no longer listed among the finished calls.
- Stopping the capture of one share from the menu of macOS could keep the next share out of the video.
- The guide said that the system log is read to the end of the recording. It is read to the end of the call, also after you stop the recording.

## 0.1.3 - 2026-12-29

### Changed

- The popover has two tabs. **Now** shows the session and the last finished call; **Recordings** lists the calls of the last 7 days as rows that open in place, one at a time. A call with notes no longer opens the notes window when you click it: use **Open notes** in its recap.
- Only the last finished call keeps its recap open. Earlier ones become rows when another call ends, when a recording starts, or after a relaunch on a later day. A row shows a video being moved, a failed move, an interrupted recording, notes running, ready or not completed, and a question not sent; a dot on **Recordings** points to what needs a look.
- **Settings…**, **Quit**, the calls folder and the update check are in a bar at the bottom of the popover that never scrolls away. <kbd>⌘</kbd><kbd>,</kbd> and <kbd>⌘</kbd><kbd>Q</kbd> work while the popover is open.
- The DMG opens as an installer panel: the app on the left, Applications on the right and an arrow between them, without toolbar or sidebar.

### Fixed

- In a local build, the update button says in its tooltip that local builds do not check for updates; while a check is running it says so.
- A question written and not sent is kept when the recap is minimized and across a relaunch.

## 0.1.2 - 2026-12-29

### Changed

- While you present your entire screen or a window in Meet, the video now shows it instead of the Meet window. Which one it is comes from the system log of macOS, read from the moment a call is found to the end of the recording; it takes an administrator account, and without it a window stays out and the display is a guess. Each share has one window or screen: in doubt, the video stays on the Meet window until the next share. It is on by default, also for existing installations. Turn it off with **Also capture the screen or window I present** in the popover or in Settings, where the choice is now kept. Until now the switch was off at every launch and only took keyframes of the main display.
- `meta.json` lists the stretches with the presented screen or window in `presented`. When a keyframe of the Meet window and one of what you present fall in the same second, the second one is kept.

### Fixed

- With Meet's home page open in one Chrome window and the call in another, the app could record the home page. It now takes the window with the meeting.
- When the Meet tab is moved into another window and the old window stays open, the recording goes on with the new one instead of staying on the old one. A window closes when its only tab is moved: the recording then goes on in a second file, as before.
- The call name no longer includes the speaker icon Chrome adds to the title while the tab plays audio.

## 0.1.1 - 2026-12-24

### Added

- Synthetic call-notes evaluations: a headless Claude and Codex runner and offline checks for quotes, names and prompt injection (docs/developer/evals.md).

### Fixed

- A failed placement keeps edits saved during rollback and reports where the previous version was backed up.
- Setup and Settings reject a project folder already assigned to another project.
- Codex terminal commands use `codex exec` with readable output, the prepared call’s questions and restricted draft access. They are available after preparation while the call is idle.
- When another run is writing notes for the call, the app explains the conflict and offers **Retry**.
- Codex login, manual notes and resume commands use the executable found by the app.
- A retry that fails before starting a session no longer offers the previous session in the notes window.
- Unreachable project folders no longer block setup for reachable projects with everything ready.
- Setup checks screen recording permission again on **Done** and returns to the permission step if it is missing.
- Setup explains why the first skill copy failed and keeps **Copy skill** available.
- The recap menu shows a short command preview and copies or opens the complete command.
- Retry after stopping local verification or placement can reuse the drafts after reopening the app.
- Saving minutes checks that the project destinations still match preparation before copying any drafts.
- The notes runner rejects inconsistent Codex thread or turn events.
- Setup offers a discovered account that is already signed in when the default account is signed out.
- Setup avoids redundant tool checks during project edits and cancels them when the window closes.
- Concurrent model downloads preserve staged files, and quitting waits briefly for cancellation to clean them up.
- Setup and Settings show a keyboard-accessible Remove button on each project and stack project controls in narrow windows.

### Changed

- Updated to Sparkle 2.11.0.

## 0.1.0 - 2026-12-19

### Added

- English and Italian interface copy follows the preferred language in macOS. The documentation and its screenshots use English.

- First-launch setup with individual macOS permission steps, optional notes setup, a cancellable model download and per-account installation of the bundled call-notes skill. Reopen setup from **Settings…** at the saved step, even if a permission has since been revoked. The bundle and setup use the new graphite app icon.

- First-time setup selects **Open at Login** by default and applies it on **Done**. Settings shows the login item state and links to macOS approval when needed.
- Sparkle updates for public builds, with **Check for updates…** in the popover and automatic checks on by default. Local builds show that checking is unavailable.
- Developer ID, notarization and DMG release tooling, with a local ad-hoc rehearsal and a maintainer release skill.
- Menu bar app that detects Google Meet calls in Chrome and asks before recording by default. It asks whether to stop a few seconds after you leave.
- Video of the Meet window only, in HEVC, with two audio tracks: the call and your microphone.
- Floating pill with the time, both levels, marks (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>) and stop; optional keyframes of the screen you present (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>).
- Per-call working files: keyframes, contact sheets, levels, who spoke when and a 16 kHz WAV for transcription.
- End-of-call recap: save the video, or leave it in quarantine for 7 days.
- Meeting notes through Claude Code or Codex CLI, chosen per project, and a notes window with timeline, decisions, actions and transcript.
- The `call-notes` Claude Code skill, in `skill/call-notes/`.
- MIT license, security policy, contributing guide, issue forms and CI.
- **Pannello durante la registrazione** in Settings, off by default: the pill (time, levels, **Segna**) appears on screen during a recording only when it is on. The question **Call rilevata** always appears on screen, whatever the setting. The pill and the question have a × that hides them for the rest of the call, and the popover has **Mostra pannello** to bring them back. With the pill off, the mark shortcut still works (without the note field).
- While a call waits for **Registra** or **Non registrare**, the menu bar icon has its own mark (a red ring that pulses, steady with Reduce Motion), so the question is visible even with notifications off. After **Non registrare** it goes back to waiting.
- Two recording modes, **Normale** and **Discreta**. **Modalità** in Settings sets the default. Discreta shows only a minus or a plus in the menu bar, in its own colour, with no time, and never shows the recording pill, the 3-second confirmation or the **Registrazione avviata** notification; questions and errors still appear, without red. The eye next to **Registra** picks the mode for one call, and the **Discreta** switch in the popover or <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd> changes it while recording; the popover shows the mode tag.
- **Ricorda per questa riunione** in the popover remembers the mode of a meeting, by Meet code or, when the title has none, by name; its next question starts in that mode. **Riunioni ricordate** in Settings lists them, with a menu to change the mode and **Dimentica**.
- `meta.json` has `modes`, the modes of the recording with the second each began; older files read as an empty list. The log has `mode_chosen`, `mode_switched`, `remember_set` and `remember_forgotten`.
- The recap video row has **Salva…** (the save dialog, which opens in the last folder where a save succeeded) and **Non salvare**, and the choice can change while the call folder exists: **Non salvare** on a saved video moves it back into the call folder as `call.mp4` and returns it to quarantine. A call in **Ultimi 7 giorni** comes back as a recap row with its video actions.
- `skill/call-notes/scripts/place_notes.py`: the notes run now edits only files in the call folder and this script copies them into the project, so a hook that blocks the Edit and Write tools in git work trees does not stop the run.
- **La call sembra finita**: 8 seconds out of the call while recording, the app no longer stops on its own but asks on a floating panel, with **Chiudo la registrazione tra 10 s** counting down, **Chiudi ora** and **Continua a registrare**. With no answer it closes as a normal end. **Continua a registrare** does not bring the question back until the call returns and ends again, or 30 more minutes pass with no call. Every question and answer is logged (`end_ask`, `end_answered`, `end_timeout`, `end_withdrawn`).
- **Chiudi da sola dopo 10 secondi** in Settings, on by default. Off, the end question waits for an answer, and a recording with no call and no answer stops after 30 minutes.
- The notes have a fifth step, **Metto la minuta nel progetto**, and each failure shows on the step that failed, with its own card: **Minuta scritta, ma le citazioni non tornano.** (with the count) and **Riprova la minuta**, or **Minuta scritta, non ancora nel progetto.** (with the reason) and **Riprova**.
- With **Chiedi ogni volta** the question comes about 1 second after the call is found instead of 5 (**Automatico** still waits 5 seconds), and a pending call is decided again between two readings of the window list without reading it more often.
- After **Registra**, with **Pannello durante la registrazione** off, the question panel turns into a confirmation for 3 seconds (red dot, **Registrazione avviata**, running time), or shows why the recording did not start, so the recording no longer looks like a crash.
- Asks before recording: when a Meet call is found, a notification, the popover and a floating panel ask **Registra** or **Non registrare**, and nothing is captured before **Registra**. **Avvio della registrazione** in Settings switches to **Automatico**, the previous behaviour.
- When the notes are ready, the recap row has **Apri le note** and **Trascrizione** under the steps: they bring the notes window back, on the notes or on the transcript, also after it was closed or the app relaunched.

### Changed

- Updated the guides and offscreen illustrations for setup, recording, notes and privacy. The app bundle includes third-party notices.

- The menu bar icon follows the mode: in Normale the ring and dot of screen recorders with the running time, and a spinner arc while saving; in Discreta a minus in a circle while waiting and a plus in a circle while recording and saving.
- A video is not saved unless you choose **Salva…**: when the recording ends the recap starts as **Non salvato: si cancella il …**, kept in quarantine as after **Non salvare** (logged as `video_decision` `default_not_saved`), and older calls left without a choice read the same way. **Da decidere**, the blue number in the menu bar and the quarantine line under the buttons are gone, and **Minimizza** only takes the recap away.
- **La call sembra finita** shows the countdown with a ring that drains, without red in Discreta; with **Chiudi da sola dopo 10 secondi** off it says **Continuo a registrare finché non scegli**. The setting's description says what each position does.
- **Chiudi** on the recap row is now **Minimizza**: the row still goes to **Ultimi 7 giorni**, from where a click brings it back, and the video stays where it is.
- **Impostazioni** and the first-launch window open like a menu of the menu bar, every time: right under the menu bar of the screen with the app's icon, lined up with the icon and kept on that screen. They were centred, which on two monitors could leave them low.
- The app, not the Claude run, puts the notes in the project: after the run it checks the quotes on the drafts and runs `place_notes.py` itself, with `MEET_RECORDER_CALL_FOLDER` set. `run.json` no longer allows the script, and `SKILL.md` no longer runs it.
- `SKILL.md` tells the run that it has no search tool: it finds documents through the knowledge base's index and opens them with Read, never with `grep`, `find`, `ls` or `cat` in Bash.

### Fixed

- The notes never reached the project: the sandbox of the run's Bash may not write the call folder root, so `place_notes.py` failed on `notes-placed.json`. The app now runs the script itself. After a failed placement, **Retry** rechecks the drafts before copying them. The app can reuse an earlier Claude answer from `notes-run.log` on **Retry minutes**. If the answer or drafts cannot be reused, the engine runs again.
- A placement that failed was shown on **Verifico le citazioni**, as **Trascrizione pronta, la minuta non è riuscita.**
- `place_notes.py` could leave some files replaced when a rename failed halfway; it now puts back the old ones, keeps `notes-placed.json` as it was, and a call folder that cannot take the record leaves the project untouched.
- The silence before anyone else is heard (the lobby) counted as lost transcription and made the notes partial. Minutes before the first speech on the call track are no longer lost; a call track that stays silent is checked in full.
- Closing the Meet window after leaving the call ended the recording as **Registrazione interrotta**. When the app had already seen the call over, or no Meet call is left, it is now a normal end without a warning (logged as `capture_ended`); a window that closes during the call still shows the warning and starts a new recording.
- **Mostra log** broke over two lines in the narrow notes failure card; it stays on one line, and the buttons move to their own row when there is no room.
- The video of the notes window went on playing after the window was closed, since the window is kept. It now pauses when the window closes or goes to the Dock, and does not start again when the window comes back.
- **Apri trascrizione** in the recap row's failure card opened the notes window on whatever tab it had; it now opens the transcript. A recap minimized and reopened from **Ultimi 7 giorni** showed **Fai le note** again instead of where its notes stood.

- Clicking the thumbnail of a recap opens a Quick Look preview of the call's video (where it was saved, else in the call folder) in front of the popover; it is not clickable once the file is gone.
- The save panel of **Salva…** and the preview open above the popover instead of partly behind it, centred on its screen and out of its way.
- Every video choice (`save`, `decline`, `restore`, `cancelled_save_panel`) is logged as `video_decision` with its outcome. **Non salvare** is read back from `meta.json` before the row says **Non salvato**: a write that fails now shows the error with **Riprova** instead of a choice that is lost at the next launch.
- A notes run could place drafts left by an earlier run, or be aimed at another folder: `notes-draft/` is emptied at the start of every run, the app tells `place_notes.py` which call folder the run belongs to (`MEET_RECORDER_CALL_FOLDER`), and the script refuses any other folder, anything inside a `notes-draft/` folder and anything without the app's `meta.json`.
- `place_notes.py` writes every file under a temporary name first and renames them together, so a failure halfway leaves the project as it was; the files get the mode of the file they replace, or the usual one for a new file.
- The Edit rule of the run escapes `[`, `]`, `*`, `?` and `\` in the call folder's name: a call called "[Mobile] Weekly" no longer has every draft write denied.
- A run whose minute is not the one `place_notes.py` recorded (path and fingerprint) ends as partial with **Minuta scritta, non ancora nel progetto.** instead of **Note pronte**. The model's own `partial` is only logged: the app decides on the drafts and its own quote check.
- The recap row stays after the notes are done, so the video choice can still change; it goes away when you minimize it or when its folder is deleted.
- **Non salvare** on a saved video no longer freezes the popover on a slow disk (it moves the file in the background with a progress bar), and a failure of it, or of a second **Salva…**, leaves the row in a state that says what failed: **Riprova** repeats the restore, and a saved video stays shown as saved with the error.
- Saving onto the same file spelled differently (another case) no longer deletes it, and an existing destination is replaced only after the new copy has arrived.
- **Salva…** remembers its folder only after the move succeeded, and holds the popover open only while the dialog is in front (several holds are counted).
- A second call that starts within 20 seconds of an unanswered one is asked about on its own, instead of inheriting the old question or its **Non registrare**.
- **Non salvare** on an old call never sets a deletion date sooner than a day away.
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
