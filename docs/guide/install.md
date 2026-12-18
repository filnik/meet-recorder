# Install, first launch and uninstall

When a public build is available, download the DMG for Apple Silicon and macOS 15 or newer, then drag
**Meet Recorder** into **Applications**. You can also build from source on the Mac that will run it.
[Download on GitHub Releases](https://github.com/filnik/meet-recorder/releases/latest)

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

Meet Recorder opens setup under the menu bar the first time it runs. It explains each permission before **Avanti** asks macOS for it. **Indietro** returns to the previous step. Close the window at any point and resume from **Impostazioni… → Generali → Riapri configurazione**. From the second launch onward, including after updating an installation with saved setup progress, open setup from Settings.

| Step | What it enables | If denied |
|---|---|---|
| **Registrazione schermo e audio di sistema** | Finding and recording the Meet window and call audio | Meet Recorder cannot record. |
| **Microfono** | Your voice on the **Tu** track | The microphone track stays silent. |
| **Notifiche** | Alerts such as **Call rilevata** and **Registrazione avviata** in **Normale** | You can still answer the recording prompt from the menu or the floating panel. |

**Apri Impostazioni di Sistema** opens the pane for the denied permission. If macOS needs a restart after you enable screen recording, use **Ho attivato il permesso** and **Esci e riapri**, then resume setup from Settings. If the screen recording permission is revoked later, the menu bar popover shows a warning with the same link to System Settings.

**Prepara le note** checks whisper.cpp, Python 3.9 or later and the default account for each engine (Claude Code and Codex CLI). One engine with a verified account is enough. The default transcription model downloads automatically on this page into `~/.cache/whisper.cpp/models/` (about 550 MB). **Annulla** and **Solo registrazione, le note dopo** stop the transfer and delete partial files. Use **Riprova** to restart a cancelled or failed transfer. To install or sign in to a tool, copy its command into Terminal and click **Ricontrolla** afterward.

In **Progetti**, add a project folder and choose its engine and account. Each row shows the account status. If projects share an account that needs sign-in, its instructions appear once below the table. Use **Copia la skill** if the selected account needs a copy of the bundled skill. The app preserves existing copies and links. Codex uses the shared location under `~/Library/Application Support/MeetRecorder/skills/call-notes`.

**Solo registrazione, le note dopo** takes you straight to **Preferenze**. Choose your recording mode, end-of-call behavior, login item and update checks, then click **Fine**.

macOS asks for iTerm2 automation the first time you choose **Apri in iTerm**, **Continua in Claude**, or **Continua in Codex**. Find it under **System Settings → Privacy & Security → Automation**.

The global shortcuts (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> and <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>) need no Accessibility or Input Monitoring permission.

### Reset the permissions

```sh
tccutil reset All dev.neednerd.meetrecorder
```

Then quit and reopen the app.

## Start at login

During first-time setup, **Apri all'avvio del Mac** is on by default. Meet Recorder registers the login item when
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
   rm ~/.claude/skills/call-notes                            # the skill link, if you installed it
   ```

Videos you saved with **Salva…** live where you put them and are not touched, unless you saved them inside `~/Movies/Meet`. Meeting notes written into your projects (the minute in `meetings/`, the transcript in `media/`) stay there too.
