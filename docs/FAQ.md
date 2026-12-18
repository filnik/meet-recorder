# FAQ

Answers by symptom. The app's labels are in Italian and quoted as they appear. Paths, commands and defaults come from the source; see the [user guide](README.md) for the full picture.

- [Install and updates](#install-and-updates)
- [Recording](#recording)
- [After the call](#after-the-call)
- [Meeting notes](#meeting-notes)
- [Privacy and data](#privacy-and-data)
- [Limits](#limits)

## Install and updates

### I can't find a download or a Homebrew cask
There is no release yet. The first release is planned as a notarized Apple Silicon DMG and a Homebrew cask.
Today, clone the repository and run `scripts/bundle.sh`. The app is in `dist/Meet Recorder.app`. [Install guide](guide/install.md)

### macOS asks for the permissions again after every build
Without a Developer ID certificate of the team in `TEAM_ID`, `bundle.sh` signs ad hoc, and macOS treats every build as a new app.

**Solution:** set `TEAM_ID` at the top of `scripts/bundle.sh` to your own team, make sure its "Developer ID Application" certificate is in your keychain, and run `scripts/bundle.sh` again. Then grant the permissions once more.

### bundle.sh stops with "more than one identity of team"
The keychain has several Developer ID Application certificates of that team.

**Solution:** run it with one of the hashes it printed: `SIGN_IDENTITY=<hash> scripts/bundle.sh`.

### The permissions went to Terminal instead of Meet Recorder
The binary was started from a terminal (`swift run`, or `Contents/MacOS/MeetRecorder`), so macOS attributed the requests to the terminal.

**Solution:** quit it and open `dist/Meet Recorder.app` from Finder, or run `scripts/bundle.sh --open`.

### How do I update?
Public builds check automatically by default and offer **Controlla aggiornamenti…** in the popover. Use
**Impostazioni… → Generali** to change the automatic check preference. Local builds show that updates are
unavailable. Update the source and rerun `scripts/bundle.sh` to replace a local build. Your data stays outside the bundle.

### How do I resume setup after closing it?
Choose **Impostazioni… → Generali → Riapri configurazione** to resume from the saved step. This also applies after restarting the app to enable screen recording.

### Why does Meet Recorder open when I sign in?

**Apri all'avvio del Mac** is selected during first setup. **Fine** registers the app with macOS if the
switch is on. To change it, open **Impostazioni… → Generali**. If macOS needs approval, use the button
to open **System Settings → General → Login Items & Extensions**.

### How do I remove it completely?

Turn off the login item, quit with **Esci** and delete the app. Follow the [uninstall guide](guide/install.md#uninstall)
to remove call folders, settings, permissions, the skill and any models you no longer need.

## Recording

### Nothing was recorded
A call is noticed only when all of these hold for 1 second (5 seconds in **Automatico**): the app is running, it has the Screen Recording permission, a **Chrome** window has a Meet-like title, and Chrome is using the microphone input. With **Chiedi ogni volta** (the default) the app then asks, and records only after **Registra**.

**Solution:** check each one:

1. The app's icon is in the menu bar, an empty ring in Normale or a minus (⊖) in Discreta. Turn on **Apri all'avvio del Mac** in **Impostazioni… → Generali** if you want Meet Recorder to start at login.
2. **System Settings → Privacy & Security → Screen & System Audio Recording** has **Meet Recorder** on.
3. The call is in Google Chrome, not in another browser or the Meet app on a phone.
4. The window title starts with `Meet` or `Google Meet`, or contains `meet.google.com`. If yours is different, set your own pattern ([Settings](guide/settings.md#title-pattern)).
5. You stopped a recording with **Ferma** earlier in the same call: the app waits until the call has been over for 20 seconds.
6. You answered **Non registrare**, or did not answer: open the popover and press **Registra questa call** or **Registra** while the call lasts.

If all hold, read the `in_call` and `start_failed` events in today's log, `~/Library/Logs/MeetRecorder/<date>.jsonl` ([Logs and debugging](developer/debugging.md#detection-does-not-trigger)). A recording that fails to start is reported only there.

### The popover says "Meet Recorder non può registrare lo schermo"
The Screen & System Audio Recording permission is missing. Without it the app cannot see Chrome's windows.

**Solution:** click **Apri Impostazioni di Sistema**, switch **Meet Recorder** on in **Screen & System Audio Recording**, then quit and reopen the app.

### My voice track is silent
The Microphone permission is off, so the `mic` track is recorded empty.

**Solution:** open **System Settings → Privacy & Security → Microphone** and switch **Meet Recorder** on. The next recording has your voice.

### The recording stopped in the middle of the call
The recap says **Registrazione interrotta alle HH:MM — il file è leggibile fino a lì**. The capture stopped on its own while the call went on: the free disk space dropped below 1 GB, the screen capture stream stopped (for example because the Meet tab was dragged into another window), or the video writer failed. Closing the Meet window after leaving the call is a normal end and shows no warning.

**Solution:** the video is readable up to that time, because it is written in 10-second fragments. If the disk is full, free space; a full disk or a missing permission is not retried until the call ends. For a stopped stream the app starts a new recording in a new folder by itself, up to 3 times in a row.

### One call produced two folders
After a capture failure, the app starts a new recording in a new folder. Leaving the call until **La call sembra finita** closes the recording, then coming back, also starts a new one.

**Solution:** both folders appear in **Ultimi 7 giorni**; save each video you want to keep.

### It went on recording after I switched to another tab
While the recorded window exists and Chrome still uses the microphone, the call is considered in progress. The video records whatever the window shows; keyframes pause until Meet is visible again, and the gap is noted in `meta.json`.

**Solution:** this is on purpose. To stop, click **Ferma registrazione** or the stop button on the pill.

### "La call sembra finita" appeared while I was still in the call
For 8 seconds the app saw no call: Chrome stopped using the microphone, or no window showed Meet while the recorded one was gone. It asks instead of stopping.

**Solution:** click **Continua a registrare**. It does not ask again until you are back in the call and leave it, or after 30 more minutes with no call. To never close without an answer, switch off **Chiudi da sola dopo 10 secondi** in Settings.

### ⌥⌘M, ⌥⌘P or ⌃⌥⌘H does nothing
The shortcuts exist only while a recording is in progress. If another app already uses the same combination, Meet Recorder cannot take it.

**Solution:** use **Segna** on the pill, and the **Registra anche lo schermo che presento** and **Discreta** switches in the popover instead, or free the shortcut in the other app.

### I can't find the pill
It is off by default (**Pannello durante la registrazione** in Settings). When it is on, it is shown only while recording in Normale, and you may have closed it with **×** for this call or reduced it to a dot (double-click or **Riduci a un punto**). In Discreta it never appears. The question **Call rilevata** is not the pill: it always appears.

**Solution:** click **Mostra pannello** in the popover, or turn on **Pannello durante la registrazione** in **Impostazioni…**. In Discreta, switch the recording to Normale first (the **Discreta** switch in the popover, or <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd>). Look for a small dot on the screen and click it to expand the pill.

### I don't get "Registrazione avviata"
The recording is in Discreta, which posts no notification and shows no confirmation, or the Notifications permission is off. The notification is also removed as soon as the recording ends or switches to Discreta.

**Solution:** check the mode tag in the popover's recording card, and **Modalità** in **Impostazioni…** or the meeting in **Riunioni ricordate**. Otherwise open **System Settings → Notifications → Meet Recorder** and allow notifications.

### A meeting always starts in Discreta (or Normale)
The meeting is in **Riunioni ricordate**: its question starts with the eye on the remembered mode, whatever the default. Meetings are matched by Meet code, or by name when the window title has no code, so another meeting with the same name matches too.

**Solution:** clear **Ricorda per questa riunione** in the popover during the call, or click **Dimentica** next to the meeting in **Impostazioni…** → **Riunioni ricordate**. See [Remembering a meeting](guide/recording.md#remembering-a-meeting).

### Discreta still shows a recording indicator
macOS shows its own screen recording indicator in the menu bar whenever an app captures the screen. Meet Recorder cannot hide it.

**Solution:** nothing to do. Discreta hides only Meet Recorder's own signs: the time, the red, the pill, the confirmation and the start notification.

### "Tu" shows voice when only the others are talking
Through the Mac's speakers, part of the call reaches your microphone. The app estimates that leak to decide who speaks, but it cannot remove it from the `mic` track.

**Solution:** wear headphones during calls; the leak is then about zero and "who spoke when" is cleaner.

## After the call

### My video was deleted
An unsaved video stays in quarantine (7 days by default) and is then deleted with its call folder. Folders are checked at launch and every 6 hours.

**Solution:** choose **Salva…** in the recap before the date shown under the buttons. A saved video is never deleted. To keep unsaved calls longer, raise **Giorni prima di cancellare** in [Settings](guide/settings.md).

### The recap says "Non salvato" but I did not choose anything
A video is not saved unless you choose **Salva…**: when the recording ends, the app keeps it in quarantine as if you had pressed **Non salvare**, and logs it as `video_decision` with `action` `default_not_saved`. Older calls left without a choice read the same way.

**Solution:** choose **Salva…** in the recap, or in the call's row of **Ultimi 7 giorni**, before the deletion date shown in the row.

### I changed the quarantine days but an old call keeps its date
Each call folder stores its own deletion date when the recording ends.

**Solution:** the new number applies to calls recorded after the change. To keep an older call, save its video with **Salva…**; a saved video that you take back with **Non salvare** gets a date from the current number of days.

### "Non sono riuscito a spostare il video"
**Salva…** could not move the MP4: the disk is full, the destination folder no longer exists, or the system refused.

**Solution:** choose **Scegli un'altra cartella…**, or free space and click **Riprova**. Until then the video stays in quarantine.

### Old recaps are still in the popover after relaunching
Open recaps are remembered across launches. A recap leaves on its own only when its call folder is deleted.

**Solution:** click **Minimizza** on the recap. Minimizing changes nothing else: a video not saved stays in quarantine until its date, and the call stays in **Ultimi 7 giorni**.

### Where are my recordings?
In `~/Movies/Meet/`, one folder per call, with `latest` pointing to the newest. Saved videos are where you saved them (`~/Documents/Call` by default).

**Solution:** click **Apri cartella delle call** in the popover, or **Mostra nel Finder** in a recap.

## Meeting notes

### Fai le note is greyed out
No notes project is set up.

**Solution:** open **Impostazioni…** → **Progetti**, click **+** and choose the project folder. See [Settings](guide/settings.md#projects).

### Setup says a project needs sign-in
**Prepara le note** checks the default accounts. In **Progetti**, choose the account you want for each project. If an account needs sign-in, follow its instructions below the table and click **Ricontrolla**. Projects that share an account use the same sign-in.

### Can I make notes with only Codex CLI?

Yes. Install Codex CLI, sign in with `codex login`, and choose **Codex CLI** and its account under **Progetti**.
With **Accesso a Codex richiesto**, use **Accedi in iTerm** to run login for the same account and credential storage.
Claude projects stay on Claude until you change their engine. The Codex run sends selected call and project context
to OpenAI using that account. If configured, the online ticket plan is prepared in **Continua in Codex** after the headless run.

### Where do I get the call-notes skill?
Open **Impostazioni… → Generali → Riapri configurazione** and go to **Progetti**. Click
**Copia la skill** to copy it from the app bundle into the location for the selected engine.
[Install the skill](guide/notes.md#install-the-skill)

### Fai le note fails with "Claude Code non trovato"

The app could not find Claude Code or use the chosen account. Use **Apri in iTerm** to install
or sign in with that account, then run the notes again.

### Fai le note fails with "Codex CLI non trovato" or "Accesso a Codex richiesto"

Install Codex CLI from **Prepara le note** if it is missing. For sign-in, choose **Accedi in iTerm** to
run login for the selected account and credential storage. Then try again.

### "Isolamento di Codex non disponibile"

The app could not verify the required local restrictions for Codex. Check **Mostra log** and the
[Codex requirements](guide/notes.md#codex-isolation) for the minimum version and managed configuration.

### "Limite di Claude raggiunto" or "Limite di Codex raggiunto"

The selected account reached its usage limit. Click **Riprova** after the reset time if one is shown.
If transcription finished, the app can reuse it.

### "La trascrizione non è riuscita."
`prepare.py` failed or is missing, or whisper.cpp or its models are not where the skill expects them.

**Solution:** click **Mostra log** to read the error in `notes-run.log`, fix the skill or whisper.cpp, then click **Riprova**.

### "Trascrizione pronta, la minuta non è riuscita."
The transcript is done, but the notes engine did not return notes in the expected shape or did not write the minute.

**Solution:** click **Riprova la minuta**. When the last run left an answer and drafts that pass the quote check, the app only checks them and puts them in the project, without a new engine run; otherwise the minute is written again. **Apri trascrizione** opens the transcript meanwhile.

### "Minuta scritta, ma le citazioni non tornano."
The app checked the drafts against the transcript and some quotes are not in it. Nothing was put in the project.

**Solution:** click **Riprova la minuta** to write the minute again.

### "Minuta scritta, non ancora nel progetto."
The drafts passed the quote check, but `place_notes.py` could not copy them into the project, and nothing in the project changed. The detail says why, for example **Nel progetto c'è già PROVENANCE.md, diverso dalla bozza e modificato dopo l'ultima copia: non lo sovrascrivo.** when you edited a notes file after the last run.

**Solution:** fix the cause (move or rename your file), then click **Riprova**: it copies the same drafts, without a new engine run. They stay in `notes-draft/` in the call folder.

### "Cartella del progetto non trovata"
The project folder was moved or deleted after you started the notes.

**Solution:** fix the folder in **Impostazioni…** → **Progetti**, then click **Rifai le note**.

### "iTerm non è disponibile" or "Comando copiato"
iTerm2 is not installed, or macOS did not allow Meet Recorder to control it.

**Solution:** install iTerm2, or allow it in **System Settings → Privacy & Security → Automation → Meet Recorder → iTerm**. Otherwise paste the copied command into any terminal.

### The notes window says "Video non disponibile"
The video was deleted at the end of the quarantine, or the app cannot find it where it was saved.

**Solution:** the notes and transcript still work. To play the call, keep the video with **Salva** before the quarantine ends.

### The notes take a long time
Transcription runs on your Mac. The selected engine writes the minute. The app says "di solito 10–20 min per un'ora di call".

**Solution:** close the popover and wait for the **Note pronte** notification; the notes window opens on its own.

## Privacy and data

### Does Meet Recorder send my recordings anywhere?
Recording and transcription are local. When you ask for notes, Claude Code sends transcript and project context to Anthropic, or Codex CLI sends it to OpenAI. Release builds check GitHub for updates, and notes setup can download models from Hugging Face. See the [privacy guide](guide/privacy.md).

### Do the other people know I'm recording?
Meet Recorder shows its controls on your Mac. It does not notify other participants.

**Solution:** tell the other participants that you record and ask them first. Depending on where the participants are, you may need their consent.

### What does the event log contain?
Window titles of Chrome's Meet windows, Chrome's audio state, start and stop reasons, errors, sizes and CPU use, one JSON object per line. No audio or images.

**Solution:** read or delete `~/Library/Logs/MeetRecorder/`. Files are removed after the quarantine days + 1.

### Do my settings survive a rebuild?
Yes. Settings are in the `defaults` domain `dev.neednerd.meetrecorder` and projects in `~/Library/Application Support/MeetRecorder/projects.json`, both outside the app.

**Solution:** nothing to do. Permissions survive too when the build is signed with the same Developer ID.

## Limits

### Does it work with Safari, Firefox, Zoom or Teams?
No. Only Google Chrome windows are watched, and only Meet titles count.

**Solution:** join Meet calls in Chrome.

### Does it work on macOS 14?
No. The minimum is macOS 15.

**Solution:** update macOS.

### Can I switch the interface to English?
No. The interface is in Italian only.

**Solution:** none yet; this documentation translates each label where it first appears.
