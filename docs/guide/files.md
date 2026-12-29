# Files and folders

Meet Recorder writes its call files, logs and settings on your Mac. The exact JSON shapes are in [docs/contracts.md](../contracts.md).

## The call folder

Each call gets its own folder:

```
~/Movies/Meet/<yyyy-MM-dd HHmm> <title>/
```

The name is the start time and the title from the Meet window, or the meeting code when there is no title, or `Meet`. `/` and `:` become `-`, and a second folder with the same name gets ` (2)`, ` (3)`… `~/Movies/Meet/latest` is a link to the newest folder.

| File | What it holds | When |
|---|---|---|
| `call.mp4` | The Meet window, or the screen or window you present while you present it, in HEVC, plus two mono AAC tracks: `call` (the other people) and `mic` (you) | During the call |
| `meta.json` | Title, meeting code, start and end, length, where the video is, its state (`quarantine`, `saved`, `deleted`), the deletion date, the stretches when Meet was not visible, where an interruption happened, the recording modes (Normal, Discreet) and when each began, the stretches when the video shows the screen or window you presented | Start and end |
| `markers.json` | Your marks, with the second and the optional note | When you mark |
| `frames/`, `sheets/`, `frames-manifest.json` | Keyframes of the Meet window and of the screen or window you present, and contact sheets of 4 × 4 tiles | During the call; manifest and sheets at the end |
| `levels.json` | The level of each track every 0.1 seconds, in dBFS | At the end |
| `voice-activity.json` | Who spoke when: `me`, `others` or `both` | At the end |
| `audio-16k.wav` | Mono 16 kHz WAV for transcription: the call, plus your microphone only where you speak (all of it when the app cannot tell) | At the end |
| `notes-request.json` | The project, account and questions of **Make notes** | When you start the notes |
| `transcript/`, `prepared.json` | Written by the `call-notes` skill's `prepare.py` | During the notes |
| `notes-draft/` | The minute, the provenance and the proposals as the notes engine wrote them, before the app checks them and `place_notes.py` copies them into the project; cleared before a fresh writing run | During the notes |
| `notes-placed.json` | The fingerprints of the files `place_notes.py` put in the project, so a later run may replace them but never a file you edited | During the notes |
| `notes.json`, `notes-run.json`, `notes-run.log` | The notes, the state of the last run and a log of each run. New runs omit raw output from the engine and quote checker | During and after the notes |

The keyframes are taken when the picture changes (at most one every 3 seconds) and at least once a minute, up to 240 per source.

The voice activity uses both tracks. With the Mac's speakers, some of the call leaks into your microphone; the app estimates that leak and counts you as speaking only above it. With headphones the leak is about zero.

## Saved videos

When a recording ends the video stays in the call folder, not saved (`video_state` `quarantine`, `video_declined` true). **Save…** moves `call.mp4` to the place you choose and writes the new path in `meta.json` (`video_state` is `saved`). **Don't save** on a saved video moves it back as `call.mp4` (`video_state` `quarantine`, `video_declined` true). The app never deletes a saved video. The rest of the call folder is still deleted when its quarantine ends.

## Logs

| Log | Where | Kept |
|---|---|---|
| App events, one JSON object per line | `~/Library/Logs/MeetRecorder/<yyyy-MM-dd>.jsonl` | Quarantine days + 1 (8 by default) |
| Live events | `log stream --predicate 'subsystem == "dev.neednerd.meetrecorder"'` | Not stored by the app |
| Notes run | `notes-run.log` in the call folder | With the call folder |

The event log records window titles, Chrome's audio state, start and stop reasons, errors, sizes and CPU use. It does not record audio or images.

## Other files

| What | Where |
|---|---|
| Notes projects | `~/Library/Application Support/MeetRecorder/projects.json` |
| Settings | `defaults` domain `dev.neednerd.meetrecorder` |
| Meeting notes | In the project you chose: see [Meeting notes](notes.md#where-the-notes-are-written) |

## Privacy

The [privacy guide](privacy.md) describes the notes context, model downloads, update checks and consent.
