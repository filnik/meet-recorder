# Meet Recorder

App nella barra dei menu che registra da sola le call di Google Meet in Chrome, a fine call chiede se tenere il
video e, se vuoi, fa le note della call con Claude Code nel progetto che scegli. Le forme dei file condivisi fra le
parti sono fissate in `docs/contracts.md`.

## Parti

| Cartella | Cosa |
| --- | --- |
| `Sources/MeetRecorderCore` | rilevamento della call, cattura (finestra di Meet, audio della call e microfono su due tracce, keyframe), file della call, pulizia |
| `ui/` | pacchetto `MeetRecorderUI`: barra dei menu, popover con il recap a fine call, pillola durante la registrazione, Impostazioni, primo avvio, notifiche, scorciatoie |
| `notes/` | pacchetto `MeetRecorderNotes`: le tre fasi delle note (trascrizione, minuta con `claude -p`, controllo delle citazioni) e la finestra «Documento» |
| `Sources/MeetRecorderIntegration` | collega le tre parti: stato del core nei modelli della UI, azioni della UI nel core, avvio delle note |
| `Sources/MeetRecorder` | l'app: voce nella barra, popover, finestre, notifiche |

## Build, test e bundle

```bash
swift test                                   # root; anche in ui/ e notes/
scripts/bundle.sh                            # dist/Meet Recorder.app, firmata
scripts/bundle.sh --open                     # chiude la copia in esecuzione e apre quella nuova
(cd ui && swift run render)                  # PNG di tutte le schermate in ui/renders
```

`bundle.sh` firma con il Developer ID del team V82MZ523W9 se è nel portachiavi, altrimenti ad hoc (e allora macOS
richiede i permessi dopo ogni build). SwiftPM e `security` vanno lanciati fuori dalla sandbox di Claude Code.

Apri l'app, non il binario: lanciato da un terminale, il binario passerebbe i permessi al terminale. Al primo avvio
una finestra chiede Registrazione schermo e audio di sistema, Microfono e Notifiche. La prima volta che le note
aprono iTerm, macOS chiede anche il permesso di automazione.

## Progetti delle note

La lista sta fuori dal repo, in `~/Library/Application Support/MeetRecorder/projects.json`, e si modifica anche da
Impostazioni:

```json
[
  {"name": "helios-product", "path": "/Users/me/Documents/projects/helios-product", "account_config_dir": "/Users/me/.claude-work"},
  {"name": "fieldnote-crm", "path": "/Users/me/Documents/projects/fieldnote-crm", "account_config_dir": null}
]
```

`account_config_dir` è il `CLAUDE_CONFIG_DIR` dell'account; `null` = `~/.claude`. Senza il file la lista è vuota.

## Dove scrive

- Una cartella per call: `~/Movies/Meet/<yyyy-MM-dd HHmm> <titolo>/`, più il symlink `~/Movies/Meet/latest`.
  Dentro: `call.mp4`, `meta.json`, `levels.json`, `voice-activity.json`, `markers.json`, `audio-16k.wav`, `frames/`,
  `sheets/`, `frames-manifest.json`; con le note anche `notes-request.json`, `notes.json`, `notes-run.json` e il log
  `notes-run.log`. Le forme sono in `docs/contracts.md`.
- Le cartelle si cancellano dopo i giorni di quarantena (7, si cambiano in Impostazioni), al lancio e ogni 6 ore. Un
  video spostato con «Salva…» non si tocca mai.
- La minuta e i file delle note vanno nel progetto scelto (`meetings/` e `media/`, o le cartelle del suo
  `.claude/config/project.json`).
- Log dell'app: `~/Library/Logs/MeetRecorder/<yyyy-MM-dd>.jsonl`, una riga JSON per evento, tenuti 8 giorni. Dal vivo:
  `log stream --predicate 'subsystem == "dev.neednerd.meetrecorder"'`.

## Come decide

- Ogni 2 s legge le finestre di Chrome (ScreenCaptureKit) e lo stato audio per processo (Core Audio). È "in call" se
  una finestra di Chrome ha il titolo che corrisponde alla regex (`defaults write dev.neednerd.meetrecorder
  titlePattern 'Meet|meet\.google'`) e un processo di Chrome tiene l'input.
- Parte dopo 5 s in call e si ferma dopo 20 s fuori. Dopo «Ferma» non riparte finché la call non è finita da 20 s.
- «Registra anche lo schermo che presento» (⌥⌘P) aggiunge keyframe dello schermo principale, senza le finestre
  dell'app; ⌥⌘M mette un segno con una nota facoltativa. Le due scorciatoie valgono solo durante la registrazione.
