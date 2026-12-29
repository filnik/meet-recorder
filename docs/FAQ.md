# FAQ

Answers by symptom. Labels below are from the English interface. Paths, commands and defaults come from the source; see the [user guide](README.md) for the full picture.

- [Install and updates](#install-and-updates)
- [Recording](#recording)
- [After the call](#after-the-call)
- [Meeting notes](#meeting-notes)
- [Privacy and data](#privacy-and-data)
- [Limits](#limits)

## Install and updates

### Where do I download Meet Recorder?
Download the DMG from the [latest GitHub release](https://github.com/filnik/meet-recorder/releases/latest).
Homebrew installs the same DMG with `brew install --cask filnik/tap/meet-recorder`. [Install guide](guide/install.md)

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
Public builds check automatically by default and offer **Check for updates…** at the bottom of the popover. Use
**Settings… → General** to change the automatic check preference. Local builds show that updates are
unavailable, and the popover button is off. Update the source and rerun `scripts/bundle.sh` to replace a local build. Your data stays outside the bundle.

### How do I resume setup after closing it?
Choose **Settings… → General → Reopen setup** to resume from the saved step. This also applies after restarting the app to enable screen recording.

### Why does Meet Recorder open when I sign in?

**Open at Login** is selected during first setup. **Done** registers the app with macOS if the
switch is on. To change it, open **Settings… → General**. If macOS needs approval, use the button
to open **System Settings → General → Login Items & Extensions**.

### How do I remove it completely?

Turn off the login item, quit with **Quit** and delete the app. Follow the [uninstall guide](guide/install.md#uninstall)
to remove call folders, settings, permissions, the skill and any models you no longer need.

## Recording

### Nothing was recorded
A call is noticed only when all of these hold for 1 second (5 seconds in **Automatic**): the app is running, it has the Screen Recording permission, a **Chrome** window has a Meet-like title, and Chrome is using the microphone input. With **Ask every time** (the default) the app then asks, and records only after **Record**.

**Solution:** check each one:

1. The app's icon is in the menu bar, an empty ring in Normal or a minus (⊖) in Discreet. Turn on **Open at Login** in **Settings… → General** if you want Meet Recorder to start at login.
2. **System Settings → Privacy & Security → Screen & System Audio Recording** has **Meet Recorder** on.
3. The call is in Google Chrome, not in another browser or the Meet app on a phone.
4. The window title starts with `Meet` or `Google Meet`, or contains `meet.google.com`. If yours is different, set your own pattern ([Settings](guide/settings.md#title-pattern)).
5. You stopped a recording with **Stop** earlier in the same call: the app waits until the call has been over for 20 seconds.
6. You answered **Don't record**, or did not answer: open the popover and press **Record this call** or **Record** while the call lasts.

If all hold, read the `in_call` and `start_failed` events in today's log, `~/Library/Logs/MeetRecorder/<date>.jsonl` ([Logs and debugging](developer/debugging.md#detection-does-not-trigger)). A recording that fails to start is reported only there.

### The popover says "Meet Recorder can’t record the screen"
The Screen & System Audio Recording permission is missing. Without it the app cannot see Chrome's windows.

**Solution:** click **Open System Settings**, switch **Meet Recorder** on in **Screen & System Audio Recording**, then quit and reopen the app.

### My voice track is silent
The Microphone permission is off, so the `mic` track is recorded empty.

**Solution:** open **System Settings → Privacy & Security → Microphone** and switch **Meet Recorder** on. The next recording has your voice.

### The recording stopped in the middle of the call
The recap says **Recording stopped at HH:MM. The file is playable up to that point.**. The capture stopped on its own while the call went on: the free disk space dropped below 1 GB, the screen capture stream stopped (for example because the Meet window closed when its only tab was dragged into another one), or the video writer failed. Closing the Meet window after leaving the call is a normal end and shows no warning.

**Solution:** the video is readable up to that time, because it is written in 10-second fragments. If the disk is full, free space; a full disk or a missing permission is not retried until the call ends. For a stopped stream the app starts a new recording in a new folder by itself, up to 3 times in a row.

### One call produced two folders
After a capture failure, the app starts a new recording in a new folder. Leaving the call until **Has the call ended?** closes the recording, then coming back, also starts a new one.

**Solution:** both calls appear in the **Recordings** tab; save each video you want to keep.

### It went on recording after I switched to another tab
While the recorded window exists and Chrome still uses the microphone, the call is considered in progress. The video records whatever the window shows; keyframes pause until Meet is visible again, and the gap is noted in `meta.json`.

**Solution:** this is on purpose. To stop, click **Stop recording** or the stop button on the pill.

### "Has the call ended?" appeared while I was still in the call
For 8 seconds the app saw no call: Chrome stopped using the microphone, or no window showed Meet while the recorded one was gone. It asks instead of stopping.

**Solution:** click **Keep recording**. It does not ask again until you are back in the call and leave it, or after 30 more minutes with no call. To never close without an answer, switch off **Close after 10 seconds** in Settings.

### ⌥⌘M, ⌥⌘P or ⌃⌥⌘H does nothing
The shortcuts exist only while a recording is in progress. If another app already uses the same combination, Meet Recorder cannot take it.

**Solution:** use **Mark** on the pill, and the **Also capture the screen or window I present** and **Discreet** switches in the popover instead, or free the shortcut in the other app.

### I can't find the pill
It is off by default (**Panel while recording** in Settings). When it is on, it is shown only while recording in Normal, and you may have closed it with **×** for this call or reduced it to a dot (double-click or **Collapse to a dot**). In Discreet it never appears. The question **Call detected** is not the pill: it always appears.

**Solution:** click **Show panel** in the popover, or turn on **Panel while recording** in **Settings…**. In Discreet, switch the recording to Normal first (the **Discreet** switch in the popover, or <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd>). Look for a small dot on the screen and click it to expand the pill.

### I don't get "Recording started"
The recording is in Discreet, which posts no notification and shows no confirmation, or the Notifications permission is off. The notification is also removed as soon as the recording ends or switches to Discreet.

**Solution:** check the mode tag in the popover's recording card, and **Mode** in **Settings…** or the meeting in **Remembered meetings**. Otherwise open **System Settings → Notifications → Meet Recorder** and allow notifications.

### A meeting always starts in Discreet (or Normal)
The meeting is in **Remembered meetings**: its question starts with the eye on the remembered mode, whatever the default. Meetings are matched by Meet code, or by name when the window title has no code, so another meeting with the same name matches too.

**Solution:** clear **Remember for this meeting** in the popover during the call, or click **Forget** next to the meeting in **Settings…** → **Remembered meetings**. See [Remembering a meeting](guide/recording.md#remembering-a-meeting).

### Discreet still shows a recording indicator
macOS shows its own screen recording indicator in the menu bar whenever an app captures the screen. Meet Recorder cannot hide it.

**Solution:** nothing to do. Discreet hides only Meet Recorder's own signs: the time, the red, the pill, the confirmation and the start notification.

### "You" shows voice when only the others are talking
Through the Mac's speakers, part of the call reaches your microphone. The app estimates that leak to decide who speaks, but it cannot remove it from the `mic` track.

**Solution:** wear headphones during calls; the leak is then about zero and "who spoke when" is cleaner.

## After the call

### My video was deleted
An unsaved video stays in quarantine (7 days by default) and is then deleted with its call folder. Folders are checked at launch and every 6 hours.

**Solution:** choose **Save…** in the recap before the date shown under the buttons. A saved video is never deleted. To keep unsaved calls longer, raise **Days before deletion** in [Settings](guide/settings.md).

### The recap says "Not saved" but I did not choose anything
A video is not saved unless you choose **Save…**: when the recording ends, the app keeps it in quarantine as if you had pressed **Don't save**, and logs it as `video_decision` with `action` `default_not_saved`. Older calls left without a choice read the same way.

**Solution:** choose **Save…** in the recap, after opening the call in the **Recordings** tab if needed, before the deletion date shown there.

### I changed the quarantine days but an old call keeps its date
Each call folder stores its own deletion date when the recording ends.

**Solution:** the new number applies to calls recorded after the change. To keep an older call, save its video with **Save…**; a saved video that you take back with **Don't save** gets a date from the current number of days.

### "Couldn’t move the video"
**Save…** could not move the MP4: the disk is full, the destination folder no longer exists, or the system refused.

**Solution:** choose **Choose another folder…**, or free space and click **Retry**. Until then the video stays in quarantine.

### Where did the recap of an earlier call go?
Only the last finished call keeps its recap open. Earlier ones become rows of the **Recordings** tab when another call ends, when a recording starts, or after a relaunch on a later day.

**Solution:** open the **Recordings** tab and click the row. Minimizing changes nothing else: a video not saved stays in quarantine until its date.

### Where are my recordings?
In `~/Movies/Meet/`, one folder per call, with `latest` pointing to the newest. Saved videos are where you saved them (`~/Documents/Call` by default).

**Solution:** click the folder button (**Open calls folder**) at the bottom of the popover, or **Show in Finder** in a recap.

## Meeting notes

### Make notes is greyed out
No notes project is set up.

**Solution:** open **Settings…** → **Projects**, click **+** and choose the project folder. See [Settings](guide/settings.md#projects).

### Setup says a project needs sign-in
**Set up notes** checks the default accounts. In **Projects**, choose the account you want for each project. If an account needs sign-in, follow its instructions below the table and click **Check again**. Projects that share an account use the same sign-in.

### Can I make notes with only Codex CLI?

Yes. Install Codex CLI, sign in with `codex login`, and choose **Codex CLI** and its account under **Projects**.
With **Codex sign-in required**, use **Sign in in iTerm** to run login for the same account and credential storage.
Claude projects stay on Claude until you change their engine. The Codex run sends selected call and project context
to OpenAI using that account. If configured, the online ticket plan is prepared in **Continue in Codex** after the headless run.

### Where do I get the call-notes skill?
Open **Settings… → General → Reopen setup** and go to **Projects**. Click
**Copy skill** to copy it from the app bundle into the location for the selected engine.
[Install the skill](guide/notes.md#install-the-skill)

### Make notes fails with "Claude Code not found"

The app could not find Claude Code or use the chosen account. Use **Open in iTerm** to install
or sign in with that account, then run the notes again.

### Make notes fails with "Codex CLI not found" or "Codex sign-in required"

Install Codex CLI from **Set up notes** if it is missing. For sign-in, choose **Sign in in iTerm** to
run login for the selected account and credential storage. Then try again.

### "Codex isolation unavailable"

The app could not verify the required local restrictions for Codex. Check **Show log** and the
[Codex requirements](guide/notes.md#codex-isolation) for the minimum version and managed configuration.

### "Claude limit reached" or "Codex limit reached"

The selected account reached its usage limit. Click **Retry** after the reset time if one is shown.
If transcription finished, the app can reuse it.

### "Transcription failed."
`prepare.py` failed or is missing, or whisper.cpp or its models are not where the skill expects them.

**Solution:** click **Show log** to read the error in `notes-run.log`, fix the skill or whisper.cpp, then click **Retry**.

### "Transcript ready. Minutes couldn’t be written."
The transcript is done, but the notes engine did not return notes in the expected shape or did not write the minute.

**Solution:** click **Retry minutes**. If the app can reuse the saved answer and verify the drafts, it copies them into the project. Otherwise the engine writes the minute again. **Open transcript** opens the transcript meanwhile.

### "Minutes written. Some quotes couldn’t be verified."
Some quotes did not match the transcript, or the quote check failed to run or return a valid result. The app shows a mismatch count when available. Nothing was put in the project.

**Solution:** click **Retry minutes** to write the minute again.

### "Minutes written. Saving to the project failed."
The drafts passed the quote check, but `place_notes.py` could not copy them into the project, and nothing in the project changed. The detail says why, for example a message from the skill explaining that it kept your edited `PROVENANCE.md` when you edited a notes file after the last run.

**Solution:** fix the cause (move or rename your file), then click **Retry**. The app rechecks the drafts in `notes-draft/` before copying them. It runs the engine again if the saved answer or drafts are missing, the check fails or the Codex drafts no longer match the saved session.

### "Project folder not found"
The project folder was moved or deleted after you started the notes.

**Solution:** fix the folder in **Settings…** → **Projects**, then click **Make notes again**.

### Copy command is missing for a Codex project

Use **Make notes** to prepare the call first. The terminal command becomes available when the
prepared draft files are present and there is no active notes run for the call.

### "iTerm is unavailable" or "Command copied"
iTerm2 is not installed, or macOS did not allow Meet Recorder to control it.

**Solution:** install iTerm2, or allow it in **System Settings → Privacy & Security → Automation → Meet Recorder → iTerm**. Otherwise paste the copied command into any terminal.

### The notes window says "Video unavailable"
The video was deleted at the end of the quarantine, or the app cannot find it where it was saved.

**Solution:** the notes and transcript still work. To play the call, keep the video with **Save** before the quarantine ends.

### The notes take a long time
Transcription runs on your Mac. The selected engine writes the minute. The app says "usually 10–20 min for an hour-long call".

**Solution:** close the popover and wait for the **Notes ready** notification. The notes window opens on its own.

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
Yes. Meet Recorder follows your preferred language in macOS and supports English and Italian. Set a language for Meet Recorder under **System Settings → General → Language & Region → Applications**.
