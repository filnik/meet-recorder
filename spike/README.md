# meet-spike

Spike usa e getta per Meet Recorder: osserva Chrome, decide se sei in call, registra la finestra di Meet con due
tracce audio e misura tutto. Serve a rispondere alle domande aperte del piano prima di scrivere l'app.

## Build

```bash
./build.sh        # swiftc -O main.swift, firma ad hoc; lascia ./meet-spike
```

## Permessi (vanno a iTerm2, non al binario)

- **Registrazione schermo e audio di sistema**: Impostazioni di Sistema > Privacy e sicurezza > Registrazione schermo e
  audio di sistema > attiva iTerm. Se l'errore resta, chiudi e riapri iTerm (si chiudono le sessioni aperte).
- **Microfono**: stessa pagina, voce Microfono.

Senza il primo lo spike esce con codice 2 e stampa l'errore di ScreenCaptureKit
(`SCStreamErrorDomain -3801`, "L'utente ha rifiutato i permessi TCC…"); senza il secondo esce con codice 3.
All'8 dicembre iTerm2 aveva il Microfono ma non la Registrazione schermo.

## Smoke test (20 secondi, senza call)

Con una finestra di Chrome aperta:

```bash
./meet-spike watch --out /tmp/meet-smoke --force --title-regex 'Google Chrome'
# dopo ~20 s: Ctrl-C
```

Deve stampare "REC avviata", poi il `summary.json`. Controlla che `ffprobe_streams` abbia 1 video (hevc) e 2 audio
(aac), che `/tmp/meet-smoke/001/levels.jsonl` abbia righe per `call` e `mic`, e leggi `mb_per_hour` e `cpu_avg_pct`.
Se la regex non trova nulla, prova un pezzo del titolo della scheda aperta.

## Call di prova

```bash
./meet-spike watch --out ~/Movies/meet-spike/$(date +%Y%m%d-%H%M)
# alla fine del protocollo: Ctrl-C
```

- La registrazione parte da sola dopo 5 s di "in call" (finestra di Chrome con titolo `Meet|meet\.google` e un
  processo `com.google.Chrome*` con l'input audio attivo) e si ferma dopo 20 s fuori dalla call.
- Se entro 10 s dall'ingresso non compare "REC avviata", ferma con Ctrl-C e rilancia aggiungendo `--force`: registra
  la prima finestra che corrisponde alla regex, senza guardare l'audio. Lo stato audio finisce comunque in
  `events.jsonl`, ed è già una risposta.
- Opzioni: `--title-regex '<re>'` cambia la regex del titolo, `--force` ignora l'audio.

### Protocollo (~10 minuti)

Annota l'ora dell'orologio di ogni passo (o scrivila a Claude in chat) e se usi le casse o le cuffie.

1. Apri `meet.new` in una scheda di Chrome.
2. Entra dal telefono (un altro account o come ospite) e ammettilo.
3. Parla dal Mac per 20 s, poi dal telefono per 20 s.
4. Metti in muto il Mac dentro Meet per 30 s, mentre parla il telefono.
5. Il telefono presenta il suo schermo per 30 s.
6. Sul Mac passa a un'altra scheda di Chrome per 20 s, torna su Meet, poi copri Chrome con un'altra app per 20 s.
7. Il Mac presenta una scheda di Chrome per 30 s.
8. Abbandona la call, aspetta 40 s, chiudi la scheda. Poi Ctrl-C nel terminale.

### Dopo il test

- Apri `001/call.mp4` in QuickTime: si devono sentire tutte e due le voci (domanda f).
- Frame da guardare, ai secondi del video (non all'ora dell'orologio):

  ```bash
  ./frames.sh ~/Movies/meet-spike/<cartella>/001/call.mp4 30,95,180,240
  # scrive <cartella>/001/frames/frame-<secondi>s.jpg
  ```

  Per passare dall'ora al secondo: in `summary.json` ogni riga delle timeline ha `clock` (ora) e `t` (secondi dal primo
  frame del video); `video_t0` è l'ora del secondo 0.

## Cosa scrive

Nella cartella di `--out`:

- `events.jsonl`: una riga JSON a ogni cambiamento, controllato ogni 2 s.
  - `windows`: le finestre il cui titolo corrisponde alla regex, più le finestre di Chrome che corrispondevano prima
    (così si vede il titolo dopo il cambio di scheda e dopo l'uscita): bundle, pid, id, frame, `on_screen`, `matches`.
  - `audio`: i processi `com.google.Chrome*` con `in`/`out` (IsRunningInput/Output), il nostro processo (`self`),
    chi tiene aperto un input (`input_users`) e `mic_device.running_somewhere`.
  - `in_call`: la decisione (`chrome_window`, `chrome_input`, `keep_alive`).
  - `rec_start`, `video_start`, `audio_format`, `content_rect`, `window_resized`, `stats` (ogni 30 s: byte e CPU),
    `stream_error`, `rec_error`, `rec_stop`.
- `001/`, `002/`, …: una cartella per registrazione.
  - `call.mp4`: HEVC hardware, lato lungo 1920, 10 fps, obiettivo 1,2 Mbit/s; traccia audio 1 = `call` (audio di
    Chrome), traccia 2 = `mic`, AAC mono 48 kHz a 64 kbit/s. Frammenti ogni 10 s.
  - `levels.jsonl`: RMS in dBFS ogni 100 ms per traccia (`t` in secondi del video).
  - `summary.json`: durata, byte, `mb_per_hour`, CPU media e di picco, frame scritti e stato dei frame, buchi video
    oltre 1 s (`gaps_over_1s`), campioni per traccia, flussi di ffprobe, timeline dei titoli e dell'audio di Chrome.
- `watch-summary.json`: alla chiusura, le timeline di tutta la sessione, anche dopo l'ultima registrazione.

## Dove guardare per ogni domanda

| Domanda | Dove |
| --- | --- |
| a. Titoli in lobby, in call, dopo l'uscita, al cambio scheda | `title_timeline` |
| b. Input/output di Chrome in muto e dopo "Abbandona"; il nostro microfono non conta | `chrome_audio_timeline`, eventi `audio` (`self`, `input_users`) |
| c. Cattura con Chrome coperto | `video.gaps_over_1s`, `frame_status`, frame del passo 6 |
| d. Audio dell'app e microfono separati | `audio.call` / `audio.mic` in `summary.json`, `levels.jsonl` |
| e. MB l'ora e CPU | `mb_per_hour`, `cpu_avg_pct`, `cpu_peak_pct` |
| f. Due tracce in QuickTime | ascolto di `call.mp4` |
| g. Cosa mostra Meet quando presenti tu | frame del passo 7 |

## Scelte da sapere

- Durante una registrazione la finestra registrata conta come "ancora in call" anche se il titolo non corrisponde
  più (cambio di scheda), finché Chrome tiene l'input: è `keep_alive`. Senza, i 20 s su un'altra scheda del passo 6
  chiuderebbero il file. `in_call` resta la regola stretta.
- I frame `idle` non vengono scritti: con la finestra ferma il video ha buchi, e `frames.sh` prende l'ultimo frame
  scritto prima del secondo chiesto.
- Il video resta alla dimensione iniziale: se ridimensioni la finestra il contenuto viene adattato dentro, e
  l'evento `window_resized` lo segnala.
- I nomi delle tracce (`call`, `mic`) sono nel file (`udta/titl`), ma ffprobe non li mostra: vale l'ordine.
- Dopo un errore di SCStream il file viene chiuso e, se sei ancora in call, parte una registrazione nuova nella
  cartella successiva; dopo tre fallimenti di fila lo spike esce.

## Già verificato senza cattura (buffer sintetici, 8 dicembre)

- Le impostazioni del writer sono accettate: HEVC solo hardware (`hvc1`, Main), due tracce AAC mono, tutte e due
  abilitate e senza gruppo alternativo.
- Un microfono a 44,1 kHz stereo viene convertito in AAC 48 kHz mono.
- Con `kill -9` a 24 s il file resta leggibile fino a 20 s; alla chiusura normale diventa un MP4 normale.
- L'API CoreAudio per processo elenca `com.google.Chrome` e `com.google.Chrome.helper`.

Non ancora provato dal vero: tutto quello che passa da ScreenCaptureKit (elenco finestre, cattura, audio, microfono).
