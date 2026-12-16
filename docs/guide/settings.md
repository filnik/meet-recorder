# Settings

Open the popover and choose **Impostazioni…** (Settings…). Changes are saved as you make them.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/settings-dark.png">
  <img alt="The Impostazioni window: a Progetti table with name, folder and account columns and plus and minus buttons, the Avvio della registrazione menu, the Pannello durante la registrazione and Chiudi da sola dopo 10 secondi switches, the Video folder for Salva…, and the Quarantena days" src="../images/settings-light.png" width="450">
</picture>

<a id="projects"></a>

## Progetti (Projects)

"Il comando delle note parte nella cartella del progetto, con il suo account." The notes command starts in the project's folder, with its account.

| Column | What it holds | Default |
|---|---|---|
| **Nome** (Name) | The name shown in the recap's project picker. Click to edit. | The folder's name |
| **Cartella** (Folder) | The project root where `claude` runs. Click to choose another folder. | The folder you picked |
| **Account** | The Claude account: `claude` is `~/.claude`; any other entry is a `~/.claude-<name>` folder, passed as `CLAUDE_CONFIG_DIR`. | `claude` |

- **+** asks for a folder and adds a project.
- **−** removes the selected project (click a row to select it).

The **Account** menu lists the default account, every `~/.claude-<name>` folder in your home, and the accounts already used by a project.

The list is stored in `~/Library/Application Support/MeetRecorder/projects.json`, which you can also edit by hand:

```json
[
  {"name": "my-project", "path": "/Users/me/Projects/my-project", "account_config_dir": "/Users/me/.claude-work"},
  {"name": "side-notes", "path": "/Users/me/Projects/side-notes", "account_config_dir": null}
]
```

`account_config_dir: null` means the default `~/.claude`. Without the file the list is empty and **Fai le note** is disabled.

<a id="recording-start"></a>

## Registrazione (Recording)

**Avvio della registrazione** (Recording start): what happens when you join a Meet call.

| Choice | What happens |
|---|---|
| **Chiedi ogni volta** (Ask every time) | The default. The app asks with a floating panel, a notification and the popover, and records only after **Registra**. See [Recording a call](recording.md#the-question-before-recording). |
| **Automatico** (Automatic) | Recording starts on its own after 5 seconds in the call. |

A change applies from the next call.

**Pannello durante la registrazione** (Panel while recording): off by default. It governs only the pill. Off, nothing floats on screen during a recording, only the menu bar icon and the popover, and <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> still marks (without the note field). On, the pill with the time, the levels and **Segna** appears during the call, with a **×** to hide it for the rest of that call; **Mostra pannello** in the popover brings it back. The question **Call rilevata** appears on screen whatever this setting says. See [The pill](recording.md#the-pill).

**Chiudi da sola dopo 10 secondi** (Close on its own after 10 seconds): on by default. When the call seems over, the app asks **La call sembra finita** on a floating panel. On, the recording closes when nobody answers within 10 seconds. Off, the app keeps recording and waits for **Chiudi ora** or **Continua a registrare**, up to 30 minutes with no call. See [The end of a call](recording.md#the-end-of-a-call).

## Video

**Cartella per «Salva…»** (Folder for Save…): where the save panel opens the first time. Default `~/Documents/Call`. After that the panel starts from the last folder where a save succeeded.

## Quarantena (Quarantine)

**Giorni prima di cancellare** (Days before deleting): how long an unsaved video and the call's working folder are kept. Default 7. Type a number or use the arrows.

The value applies to calls recorded after the change, and to an older call when you choose **Non salvare** or close its recap. The app also keeps its own log files for one day longer than this.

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
| Recording start, save folder, quarantine days, title pattern, open recaps, last project, notes window position | `defaults` domain `dev.neednerd.meetrecorder` |
| Notes projects | `~/Library/Application Support/MeetRecorder/projects.json` |

Both survive a rebuild of the app.
