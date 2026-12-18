# Install, first launch and uninstall

There is no public release yet. Build from source using the steps below.

For 0.1.0, the planned download is the notarized `Meet-Recorder-0.1.0.dmg` for Apple Silicon and macOS 15 or newer.
Once it is published on [GitHub Releases](https://github.com/filnik/meet-recorder/releases), open the DMG and drag
**Meet Recorder** into **Applications**. Once the tap entry is published, Homebrew will install the same DMG:

```sh
brew install --cask filnik/tap/meet-recorder
```

See the [release guide](../developer/releasing.md) for the distribution plan.

## Build the app

You need macOS 15 or newer and Xcode 26 or newer (Swift 6.2). SwiftPM downloads the Sparkle framework.

```sh
git clone https://github.com/filnik/meet-recorder.git
cd meet-recorder
scripts/bundle.sh
```

The script builds a release binary, wraps it in `dist/Meet Recorder.app` and signs it. The app has no Dock icon; it lives in the menu bar.

- `scripts/bundle.sh --open` also quits the copy that is running and opens the new one.
- The bundle id is `dev.neednerd.meetrecorder`. You need it for the `defaults` and `tccutil` commands on this page.

You can run the app from `dist/` or move it to `/Applications`. Always open the app bundle, not `Contents/MacOS/MeetRecorder` from a terminal: macOS would give the permissions to the terminal instead of the app.

## Signing

`bundle.sh` looks in your keychain for a **Developer ID Application** certificate of the team written in `TEAM_ID` at the top of the script:

| What the keychain holds | What the script does |
|---|---|
| One certificate of that team | Signs with it. Permissions survive rebuilds. |
| Several certificates of that team | Stops and lists them. Set `SIGN_IDENTITY` to one of the hashes and run it again. |
| None | Signs ad hoc. macOS asks for the permissions again after every build. |

`TEAM_ID` is the maintainer's team, so on any other Mac the build is signed ad hoc. To sign with your own Developer ID, change `TEAM_ID` to your team ID.

The build is never notarized: the script signs with the hardened runtime and no secure timestamp, as a local build.

## First launch

Setup opens automatically on first launch. Reopen it at the saved step through
**Impostazioni… → Generali → Riapri configurazione**. **Indietro** returns to the previous step.

### 1. Schermo

Allow Screen & System Audio Recording so Meet Recorder can find the Chrome window and record its video and call audio.
Recording needs this permission. **Apri Impostazioni di Sistema** opens the settings pane. If macOS needs a restart
after you grant access, use **Ho attivato il permesso** and **Esci e riapri**, then resume setup from Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/setup-screen-dark.png">
  <img alt="Setup shows why recording needs screen and system audio access" src="../images/setup-screen-light.png" width="720">
</picture>

### 2. Microfono

Allow the microphone to record your voice on the **Tu** track. If you skip it, your track stays silent.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/setup-microphone-dark.png">
  <img alt="Setup explains the separate microphone track and offers to continue" src="../images/setup-microphone-light.png" width="720">
</picture>

### 3. Notifiche

Allow recording and notes alerts. With notifications off, the menu bar and the floating prompt still work.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/setup-notifications-dark.png">
  <img alt="Setup shows the recording alerts and the controls for notifications" src="../images/setup-notifications-light.png" width="720">
</picture>

### 4. Prepara le note

Setup checks whisper.cpp, Python 3.9 or later and the default accounts for Claude Code and Codex CLI.
You need one engine for notes. It downloads the default transcription model (about 550 MB) and the
smaller voice detection model to `~/.cache/whisper.cpp/models/`. **Annulla** stops the transfer and
removes partial files. Use **Riprova** to restart it. For missing tools or sign-ins, copy the offered
command, run it in a terminal and select **Ricontrolla**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/setup-notes-dark.png">
  <img alt="Prepara le note lists the detected tools and shows the transcription model download" src="../images/setup-notes-light.png" width="720">
</picture>

### 5. Progetti

Add a project folder and choose **Motore** and **Account**. Use **Copia la skill** if the selected
account needs the bundled skill. Setup preserves existing copies and links. Codex uses the shared
location under `~/Library/Application Support/MeetRecorder/skills/call-notes`.
See [Meeting notes](notes.md) for project and engine requirements.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/setup-projects-dark.png">
  <img alt="Two fictional projects with Claude Code and Codex CLI selected in the Motore column" src="../images/setup-projects-light.png" width="720">
</picture>

### 6. Preferenze

Choose recording behavior, startup and update checks. **Apri all'avvio del Mac** is selected by default
during the first setup and **Fine** applies your choice. Automatic checks are on by default for release builds.
Local builds show the switch without checking for updates.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/setup-preferences-dark.png">
  <img alt="Preferenze shows the recording controls and the enabled startup and automatic update checks" src="../images/setup-preferences-light.png" width="720">
</picture>

Choose **Solo registrazione, le note dopo** on a notes screen to go straight to **Preferenze**.
The short setup has four steps: **Schermo**, **Microfono**, **Notifiche** and **Preferenze**.

macOS asks for iTerm2 automation the first time you choose **Apri in iTerm**, **Continua in Claude**, or **Continua in Codex**. Find it under **System Settings → Privacy & Security → Automation**.

The global shortcuts (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> and <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>) need no Accessibility or Input Monitoring permission.

### Reset the permissions

```sh
tccutil reset All dev.neednerd.meetrecorder
```

Then quit and reopen the app.

## Start at login

During first-time setup, **Apri all'avvio del Mac** is on by default. Meet Recorder registers itself with macOS as a login item when
you click **Fine** with the switch on. You can change the system setting at any time under **Impostazioni… → Generali**.
If macOS asks for approval, click **Apri Impostazioni di Sistema** and allow Meet Recorder in **General → Login Items & Extensions**.

## Updates

In a public build, choose **Controlla aggiornamenti…** from the popover to check now. Automatic checks are on by
default and you choose when to install an update. The switch is under **Impostazioni… → Generali**. Local builds
save your choice for a later public build and do not check for updates themselves.

For a source build, pull and build again:

```sh
git pull
scripts/bundle.sh --open
```

Your recordings, settings and projects are outside the app bundle and survive a rebuild.

<a id="uninstall"></a>

## Uninstall

To remove Meet Recorder and its data:

1. Turn off **Apri all'avvio del Mac** if it is on. Click the menu bar icon and choose **Esci** (Quit). If a recording is in progress, the app closes the file properly before it quits.
2. Delete the app: `dist/Meet Recorder.app`, or the copy you moved to `/Applications`.
3. Remove its data and settings:

   ```sh
   rm -rf ~/Movies/Meet                                      # call folders still in quarantine
   rm -rf ~/Library/Logs/MeetRecorder                        # event logs
   rm -rf ~/Library/Application\ Support/MeetRecorder        # the notes projects list
   defaults delete dev.neednerd.meetrecorder                 # settings and window positions
   tccutil reset All dev.neednerd.meetrecorder               # permissions
   ```

Videos you saved with **Salva…** live where you put them and are not touched, unless you saved them inside `~/Movies/Meet`. Meeting notes written into your projects (the minute in `meetings/`, the transcript in `media/`) stay there too.

If you installed the skill into a Claude account and no longer use it, remove that account's
`skills/call-notes` copy or link. Removing Meet Recorder's Application Support folder also removes
its shared Codex skill. You can remove the model files from `~/.cache/whisper.cpp/models/` if you
no longer use them with whisper.cpp or another app.
