# Meet Recorder

App nella barra dei menu che registra da sola le call di Google Meet in Chrome e prepara la cartella della call per
le note. Questa è la fase 1: il nucleo (rilevamento, cattura, file della call, pulizia) più una barra dei menu minima
per provarlo dal vero. La UI vera arriva nella fase 2; le forme dei file sono fissate in `docs/contracts.md`.

## Build, test e bundle

```bash
swift build
swift test                   # Swift Testing
scripts/bundle.sh            # dist/Meet Recorder.app, firmata
scripts/bundle.sh --open     # chiude la copia in esecuzione e apre quella nuova
```

`bundle.sh` firma con il Developer ID del team V82MZ523W9 se è nel portachiavi, altrimenti ad hoc, e lo scrive
("Signed: …"). Con il Developer ID i permessi restano validi fra una build e l'altra; con la firma ad hoc macOS li
richiede dopo ogni build. SwiftPM e `security` vanno lanciati fuori dalla sandbox di Claude Code.

## Avvio

Apri l'app, non il binario: `open "dist/Meet Recorder.app"`. Lanciato da iTerm, il binario passerebbe i permessi
al terminale.

- Al primo avvio macOS chiede il **Microfono**: consentilo.
- **Registrazione schermo e audio di sistema**: Impostazioni di Sistema > Privacy e sicurezza > attiva
  "Meet Recorder", poi esci dall'app e riaprila. Senza, nel menu compare "Non posso vedere le finestre…".
- La regex del titolo si cambia con
  `defaults write dev.neednerd.meetrecorder titlePattern 'Meet|meet\.google'`.

Nel menu: lo stato (in attesa, call trovata, registrazione con il tempo, salvataggio), gli avvisi
("Registrazione interrotta alle HH:MM", permessi), Ferma ed Esci. Esci con una registrazione in corso chiude prima il
file e scrive i file finali.

## Come decide

- Ogni 2 s legge le finestre di Chrome (ScreenCaptureKit) e lo stato audio per processo (Core Audio). È "in call" se
  una finestra di Chrome ha il titolo che corrisponde alla regex e un processo `com.google.Chrome*` tiene l'input.
- Parte dopo 5 s in call e si ferma dopo 20 s fuori. Finché la finestra registrata esiste e Chrome tiene l'input,
  la registrazione continua anche su un'altra scheda; quell'intervallo finisce in `not_visible` e non produce frame.
- Dopo Ferma non riparte finché la call non è finita da 20 s. Se la cattura si interrompe riparte in una cartella
  nuova; dopo tre errori di fila, o per permesso negato o disco pieno, aspetta la fine della call.

## Dove scrive

`~/Movies/Meet/<yyyy-MM-dd HHmm> <titolo>/`, più il symlink `~/Movies/Meet/latest`:

| File | Contenuto |
| --- | --- |
| `call.mp4` | HEVC hardware, lato lungo 1920, 10 fps, ~1,2 Mbit/s; traccia audio 1 `call` (Chrome), 2 `mic`, AAC mono 64 kbit/s; frammenti ogni 10 s |
| `meta.json` | inizio, fine, titolo, codice, durata, dove sta il video e il suo stato, intervalli `not_visible`, `interrupted_at_s` |
| `levels.json` | RMS in dBFS ogni 100 ms per traccia, riscritto ogni 30 s e allo stop |
| `frames/`, `sheets/`, `frames-manifest.json` | keyframe a 1600 px, sheet 4×4 da 480×270, tier 1 di `extract_frames.py` con `mode: "live"`; i frame dello schermo presentato hanno `"source": "display"` |
| `voice-activity.json` | rientro stimato delle casse (`bleed_gain_db`) e segmenti `me`, `others`, `both` |
| `audio-16k.wav` | mono 16 kHz 16 bit: chiamata + microfono × gate("me"); con il rientro non stimabile il microfono resta sempre dentro |
| `markers.json` | segni con nota facoltativa (API pronta, la scorciatoia arriva nella fase 2) |

Le cartelle si cancellano 7 giorni dopo la call, al lancio e ogni 6 ore. Un video spostato con "Salva…" non si tocca
mai, e una cartella che ne contiene uno resta.

Log: `~/Library/Logs/MeetRecorder/<yyyy-MM-dd>.jsonl`, una riga JSON per evento, tenuti 8 giorni. Dal vivo:
`log stream --predicate 'subsystem == "dev.neednerd.meetrecorder"'`.

## Codice

`Sources/MeetRecorderCore`:

- `CallDetector`: la macchina a stati, pura;
- `SystemProbe`: finestre e audio per processo;
- `Recorder`: stream della finestra e writer, livelli, keyframe, secondo stream sullo schermo;
- `KeyframeDetector` e `Keyframes`: detector puro, JPEG, sheet e `FramesManifest`;
- `VoiceActivity`: rientro e segmenti, puro;
- `WhisperAudio`: il WAV dalle due tracce dell'mp4;
- `CallFolder` e `Retention`: nomi, file della cartella, "Salva…", pulizia;
- `RecordingController`: tiene insieme tutto, è quello a cui si lega la UI (stato, avvisi, livelli dal vivo
  "Tu" e "Chiamata", `setRecordsDisplay`, `addMarker`, `saveVideo`, `stop(discard:)`).

Tutti i numeri regolabili sono in `Settings.swift`.

## Domande aperte: dove le risponde il log

Nessuna cattura vera è stata fatta finora: la prima call dirà come stanno le cose. Eventi da cercare nel `.jsonl`:

| Domanda | Dove |
| --- | --- |
| Titolo della finestra in lobby, in call, dopo l'uscita, al cambio scheda | `windows` (a ogni cambiamento, anche le finestre che corrispondevano prima) |
| Input e output di Chrome in muto e dopo "Abbandona"; il nostro microfono non deve contare | `audio` (`chrome`, `self`, `input_users`), `in_call` |
| Cattura con Chrome coperto o minimizzato | `stats.frame_status`, `rec_stop.gaps_over_1s`, i frame del momento |
| Le due tracce separate, formato di arrivo | `audio_format`, `rec_stop.audio`, `levels.json` |
| MB l'ora e CPU reali | `stats` ogni 30 s, `rec_stop.mb_per_hour`, `rec_stop.cpu_avg_pct` |
| QuickTime mixa le due tracce? | ascolto di `call.mp4` |
| Cosa mostra Meet quando presenti tu | i frame del momento; poi "Registra anche lo schermo che presento" (`display_capture`) |
| HEVC hardware accettato | `rec_start.hardware_encoder_required`, `warning` |
| La finestra chiusa ferma lo stream? | `stream_error`, `stream_inactive`, `rec_error` |
| Soglie dei keyframe: le webcam fanno scattare? | `keyframe` (`reason`, `changed`), `stats.keyframe_jumps`, `stats.busy_share` |
| Stima del rientro con casse e con cuffie | `voice_activity` (`bleed_gain_db`, `bleed_frames`, pavimenti, `me_s`, `others_s`) |
| Riconferma periodica di Registrazione schermo | `launch.screen_preflight`, `error` con `SCShareableContent`, `start_failed` |
| Microfono negato con `captureMicrophone` attivo | `launch.mic_tcc`, `start_failed`, `rec_stop.audio.mic.samples` |
| Spazio che finisce | `stats.free_bytes`; sotto 1 GB la registrazione si chiude da sola con "disco pieno" |

Se la stima del rientro sbaglia, il ripiego previsto dal piano è già nel codice: senza abbastanza chiamata da misurare
il microfono resta sempre nel WAV e "me" richiede che il microfono superi la chiamata stessa.
