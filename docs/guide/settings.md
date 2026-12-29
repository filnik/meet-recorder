# Settings

Open the popover and choose **Settings…** at the bottom, or press <kbd>⌘</kbd><kbd>,</kbd>. The window opens like a menu of the menu bar: right under the menu bar of the screen where the app's icon is, lined up with the icon, every time. Changes are saved as you make them.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/settings-dark.png">
  <img alt="Settings shows the General controls for reopening setup, start at login and update checks, then project, recording, remembered meeting, video and quarantine settings" src="../images/settings-light.png" width="450">
</picture>

## General

- **Reopen setup** opens setup at the saved step, including after a restart to grant screen recording. If you finished setup with **Record only for now**, choose **Set up notes** in the reopened window. Setup checks the engines’ default accounts first. Choose each project’s account in **Projects**.
- **Open at Login** opens Meet Recorder when you sign in. First-time setup selects it by default and
  applies that choice when you click **Done**. Settings shows the current system state. If macOS requires approval,
  choose **Open System Settings** and allow Meet Recorder under **General → Login Items & Extensions**.
- **Check for updates automatically** checks for new versions in public builds. It starts on and
  you decide when to install an update. Local builds save the preference for a later public build. To check now in
  a public build, choose **Check for updates…**, the button with the down arrow at the bottom of the popover.

<a id="projects"></a>

## Projects

Both engines use the project's account. Claude Code and manual commands start in the project folder. **Make notes** runs Codex CLI in a temporary folder with read access to the project.

| Column | What it holds | Default |
|---|---|---|
| **Name** | The name shown in the recap's project picker. Click to edit. | The folder's name |
| **Folder** | The project root the notes engine uses. Click to choose another folder. | The folder you picked |
| **Engine** | Claude Code or Codex CLI. Existing projects keep Claude until you switch them. | Claude Code |
| **Account** | Claude uses `CLAUDE_CONFIG_DIR`; Codex uses `CODEX_HOME`. | `~/.claude` or `~/.codex` |
| **Codex model / Reasoning** | Codex model ID and reasoning effort for this project. A blank model lets Codex select its own default for the signed-in account. | CLI default / `medium` |
| **Credential storage** | Codex credential storage for the account. Automatic uses file storage when the CLI’s auth file exists, and Keychain otherwise. Choose **File** or **Keychain** to override. | Automatic |

- **+** asks for a folder and adds a project.
- **−** removes the selected project (click a row to select it).

The **Account** menu shows accounts for the selected engine. For Codex it lists `~/.codex`, `~/.codex-*`, the launch environment’s `CODEX_HOME` and saved directories. Use **Choose directory…** for another Codex home. A run records its own engine, account and Codex credential storage for retry and resume.

The list is stored in `~/Library/Application Support/MeetRecorder/projects.json`, which you can also edit by hand:

```json
[
  {"name": "progetto-esempio", "path": "/demo-home/recorder/Projects/progetto-esempio", "account_config_dir": "/demo-home/recorder/.claude-demo"},
  {"name": "orbit-app", "path": "/demo-home/recorder/Projects/orbit-app", "notes_engine": "codex", "account_config_dir": null}
]
```

With `account_config_dir: null`, the engine uses its default directory (`~/.claude` or `~/.codex`). An omitted `notes_engine` means Claude. Without the file the list is empty and **Make notes** is disabled.

<a id="recording-start"></a>

## Recording

**Recording start**: what happens when you join a Meet call.

| Choice | What happens |
|---|---|
| **Ask every time** | The default. The app asks with a floating panel, a notification and the popover, and records only after **Record**. See [Recording a call](recording.md#the-question-before-recording). |
| **Automatic** | Recording starts on its own after 5 seconds in the call. |

A change applies from the next call.

**Mode**: the default mode of a recording, **Normal** (the default) or **Discreet**. Under it, what the chosen mode does: "Red dot and timer in the menu bar" for Normal; for Discreet "Only − and + in the menu bar. Timer, panels, and notifications are hidden. macOS still shows its recording indicator". A meeting you remembered keeps its own mode, and the eye on the question changes it for one call. See [Normal and Discreet](recording.md#normal-and-discreet).

**Panel while recording**: off by default. It governs only the pill. Off, nothing floats on screen during a recording, only the menu bar icon and the popover, and <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> still marks (without the note field). On, the pill with the time, the levels and **Mark** appears during the call, with a **×** to hide it for the rest of that call; **Show panel** in the popover brings it back. The question **Call detected** appears on screen whatever this setting says. In Discreet the pill never appears. See [The pill](recording.md#the-pill).

**Close after 10 seconds** is on by default. When the call seems over, **Has the call ended?** appears on a floating panel. If nobody answers within 10 seconds, the recording closes. Turn off the setting to wait for **Close now** or **Keep recording**, for up to 30 minutes with no call. See [The end of a call](recording.md#the-end-of-a-call).

**Also capture the screen or window I present** is on by default. While you present your entire screen or a window in Meet, the video shows it instead of the Meet window. It is the same switch as in the popover and applies at once. See [The screen or window you present](recording.md#the-screen-or-window-you-present).

<a id="remembered-meetings"></a>

## Remembered meetings

"The recording prompt uses the mode remembered for the Meet code or meeting name." The question starts in the remembered mode, matched by Meet code or, when there is none, by name.

Meetings are added with **Remember for this meeting** in the popover during a call (see [Remembering a meeting](recording.md#remembering-a-meeting)). Each row shows the meeting, its code (or **—** when it is remembered by name) and its mode in a menu you can change. **Forget** removes it. With no meetings the section says "No remembered meetings. Add them from the popover during a call."

## Video

**Save folder**: where the save panel opens the first time. Default `~/Documents/Call`. After that the panel starts from the last folder where a save succeeded.

## Quarantine

**Days before deletion**: how long an unsaved video and the call's working folder are kept. Default 7. Type a number or use the arrows.

The value applies to calls recorded after the change, and to an older call when you choose **Don't save**. The app also keeps its own log files for one day longer than this.

<a id="title-pattern"></a>

## Hidden setting: the Meet title pattern

A Chrome window counts as Meet when its title matches a regular expression. The default matches titles that start with `Meet` or `Google Meet` followed by a separator or nothing, and any title containing `meet.google.com`. To use your own:

```sh
defaults write dev.neednerd.meetrecorder titlePattern '^(Google )?Meet( [-–—] |: |$)|meet\.google\.com'
```

Quit and reopen the app after changing it. To go back to the default:

```sh
defaults delete dev.neednerd.meetrecorder titlePattern
```

## Where settings live

| What | Where |
|---|---|
| Recording start, mode, the screen or window you present, remembered meetings, save folder, quarantine days, title pattern, last call and unsent questions, last project, notes window position | `defaults` domain `dev.neednerd.meetrecorder` |
| Notes projects | `~/Library/Application Support/MeetRecorder/projects.json` |

Both survive a rebuild of the app.
