# Install, first launch and uninstall

Meet Recorder has no release yet. You build it from source on the Mac that will run it.

## Build the app

You need macOS 15 or newer and Xcode 26 or newer (Swift 6.2). No third-party packages are fetched.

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

On first launch a window titled **Meet Recorder**, right under the menu bar by the app's icon, says **Tre permessi, poi è pronta** (Three permissions, then it is ready). Each row has a **Consenti…** (Allow…) button, and turns into **Consentito** (Allowed) or **Negato** (Denied).

| Row in the window | macOS permission | What it enables | If denied |
|---|---|---|---|
| **Registrazione schermo e audio di sistema** | Screen & System Audio Recording | Listing Chrome's windows, recording the Meet window and the call audio | No call is ever detected or recorded. The popover says **Meet Recorder non può registrare lo schermo**. |
| **Microfono** | Microphone | Your voice, on the second audio track ("Tu") | The microphone track stays silent; "who spoke when" cannot tell you apart. |
| **Notifiche** | Notifications | The **Call rilevata**, **Registrazione avviata** and **Note pronte** notifications | No notifications. Recording and notes still work; the question about a call is still on the floating panel and in the popover. |

When a permission is denied, the window shows **Apri Impostazioni di Sistema** (Open System Settings), which opens the matching page of **System Settings → Privacy & Security**. Click **Fine** (Done) when all three are granted, or **Più tardi** (Later) to close the window. It does not open again on its own after either button.

A fourth permission appears later, and only if you use the notes: the first time the app opens a tab in iTerm2 (**Apri in iTerm** or **Continua in Claude**), macOS asks whether Meet Recorder may control iTerm2. It is listed under **System Settings → Privacy & Security → Automation**.

The global shortcuts (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> and <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>) need no Accessibility or Input Monitoring permission.

### Reset the permissions

```sh
tccutil reset All dev.neednerd.meetrecorder
```

Then quit and reopen the app.

## Start at login

The app does not add itself to the login items. If you want it running every day, add it in **System Settings → General → Login Items & Extensions**. A call that happens while the app is not running is not recorded.

## Updates

There is no built-in updater and no package manager channel. To update, pull and build again:

```sh
git pull
scripts/bundle.sh --open
```

Your recordings, settings and projects are outside the app bundle and survive a rebuild.

<a id="uninstall"></a>

## Uninstall

Meet Recorder installs no helper, daemon or login item. To remove everything it created:

1. Click the menu bar icon and choose **Esci** (Quit). If a recording is in progress, the app closes the file properly before it quits.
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
