# Settings

Open the popover and choose **Impostazioni…** (Settings…). The window opens like a menu of the menu bar: right under the menu bar of the screen where the app's icon is, lined up with the icon, every time. Changes are saved as you make them.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/settings-dark.png">
  <img alt="The Impostazioni window: a Progetti table with name, folder and account columns and plus and minus buttons, the Avvio della registrazione menu, the Modalità control with Normale and Discreta, the Pannello durante la registrazione and Chiudi da sola dopo 10 secondi switches, the Riunioni ricordate list with two meetings, the Video folder for Salva…, and the Quarantena days" src="../images/settings-light.png" width="450">
</picture>

## Generali (General)

- **Riapri configurazione** opens setup at the saved step, including after a restart to grant screen recording. If you finished setup with **Solo registrazione, le note dopo**, choose **Prepara le note** in the reopened window. Setup checks the engines’ default accounts first. Choose each project’s account in **Progetti**.
- **Apri all'avvio del Mac** opens Meet Recorder when you sign in. First-time setup selects it by default and
  applies that choice when you click **Fine**. Settings shows the current system state. If macOS requires approval,
  choose **Apri Impostazioni di Sistema** and allow Meet Recorder under **General → Login Items & Extensions**.
- **Controlla automaticamente gli aggiornamenti** checks for new versions in public builds. It starts on and
  you decide when to install an update. Local builds save the preference for a later public build. To check now in
  a public build, choose **Controlla aggiornamenti…** in the popover.

<a id="projects"></a>

## Progetti (Projects)

"Il comando delle note parte nella cartella del progetto, con il suo account." The notes command starts in the project's folder, with its account.

| Column | What it holds | Default |
|---|---|---|
| **Nome** (Name) | The name shown in the recap's project picker. Click to edit. | The folder's name |
| **Cartella** (Folder) | The project root where `claude` runs. Click to choose another folder. | The folder you picked |
| **Motore** | Claude Code or Codex CLI. Existing projects keep Claude until you switch them. | Claude Code |
| **Account** | Claude uses `CLAUDE_CONFIG_DIR`; Codex uses `CODEX_HOME`. | `~/.claude` or `~/.codex` |
| **Modello / Ragionamento** | Codex model ID and reasoning effort for this project. A blank model lets Codex select its own default for the signed-in account. | CLI default / `medium` |
| **Credenziali** | Codex credential storage for the account. Automatic uses file storage when the CLI’s auth file exists, and Keychain otherwise. Choose **File** or **Portachiavi** to override. | Automatic |

- **+** asks for a folder and adds a project.
- **−** removes the selected project (click a row to select it).

The **Account** menu shows accounts for the selected engine. For Codex it lists `~/.codex`, `~/.codex-*`, the launch environment’s `CODEX_HOME` and saved directories. Use **Scegli directory…** for another Codex home. A run records its own engine, account and Codex credential storage for retry and resume.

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

**Modalità** (Mode): the default mode of a recording, **Normale** (the default) or **Discreta**. Under it, what the chosen mode does: "Pallino rosso e tempo nella barra dei menu" (red dot and time in the menu bar) for Normale; for Discreta "Solo − e + nella barra, niente tempo, pannelli né notifiche. macOS mostra comunque il suo indicatore di registrazione" (only − and + in the menu bar, no time, panels or notifications; macOS still shows its own recording indicator). A meeting you remembered keeps its own mode, and the eye on the question changes it for one call. See [Normale and Discreta](recording.md#normale-and-discreta).

**Pannello durante la registrazione** (Panel while recording): off by default. It governs only the pill. Off, nothing floats on screen during a recording, only the menu bar icon and the popover, and <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> still marks (without the note field). On, the pill with the time, the levels and **Segna** appears during the call, with a **×** to hide it for the rest of that call; **Mostra pannello** in the popover brings it back. The question **Call rilevata** appears on screen whatever this setting says. In Discreta the pill never appears. See [The pill](recording.md#the-pill).

**Chiudi da sola dopo 10 secondi** (Close on its own after 10 seconds): on by default. When the call seems over, the app asks **La call sembra finita** on a floating panel. On, "Quando la call sembra finita, chiude se non rispondi": the recording closes when nobody answers within 10 seconds. Off, "Spenta: aspetta la tua risposta": the app keeps recording and waits for **Chiudi ora** or **Continua a registrare**, up to 30 minutes with no call. See [The end of a call](recording.md#the-end-of-a-call).

<a id="remembered-meetings"></a>

## Riunioni ricordate (Remembered meetings)

"La domanda parte con la modalità ricordata, per codice di Meet o, se manca, per nome." The question starts in the remembered mode, matched by Meet code or, when there is none, by name.

Meetings are added with **Ricorda per questa riunione** in the popover during a call (see [Remembering a meeting](recording.md#remembering-a-meeting)). Each row shows the meeting, its code (or **—** when it is remembered by name) and its mode in a menu you can change. **Dimentica** (Forget) removes it. With no meetings the section says "Nessuna riunione ricordata. Si aggiungono dal popover durante la call."

## Video

**Cartella per «Salva…»** (Folder for Save…): where the save panel opens the first time. Default `~/Documents/Call`. After that the panel starts from the last folder where a save succeeded.

## Quarantena (Quarantine)

**Giorni prima di cancellare** (Days before deleting): how long an unsaved video and the call's working folder are kept. Default 7. Type a number or use the arrows.

The value applies to calls recorded after the change, and to an older call when you choose **Non salvare**. The app also keeps its own log files for one day longer than this.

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
| Recording start, mode, remembered meetings, save folder, quarantine days, title pattern, open recaps, last project, notes window position | `defaults` domain `dev.neednerd.meetrecorder` |
| Notes projects | `~/Library/Application Support/MeetRecorder/projects.json` |

Both survive a rebuild of the app.
