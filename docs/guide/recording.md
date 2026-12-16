# Recording a call

Meet Recorder watches Chrome and notices when you are in a Meet call. By default it then asks whether to record it, and captures nothing until you answer **Registra** (Record). In [Settings](settings.md#recording-start) you can make it record on its own instead.

## When it starts and stops

Every 2 seconds the app reads the list of Chrome windows and which processes are using audio. You are "in a call" when both are true:

- a Chrome window has a title that looks like Meet (for example `Meet - Weekly sync` or `Meet – abc-defg-hij`);
- a Chrome process is using the microphone input.

| Event | What happens |
|---|---|
| In a call for 1 second | **Chiedi ogni volta** (Ask every time, the default): the app asks whether to record, see [below](#the-question-before-recording). The question costs nothing, so it comes quickly: the window list is still read every 2 seconds, and a call just found is decided again from that reading after a second, without waiting for the next one. |
| In a call for 5 seconds | **Automatico** (Automatic): recording starts in a new call folder. |
| You press **Registra** | Recording starts in a new call folder. |
| Out of the call for 8 seconds while recording | The app asks whether to stop, and goes on recording while it asks: see [The end of a call](#the-end-of-a-call). Without an answer, recording stops 10 seconds later and the last files are written. |
| Out of the call for 20 seconds while a question waits | The question goes away. |
| You switch the Meet tab to another tab, Chrome still holds the microphone | Recording goes on. Keyframes pause while the window does not show Meet, and the gap is noted in `meta.json`. |
| You click **Ferma registrazione** (Stop recording) | Recording stops. No new recording starts until the call has been over for 20 seconds. |
| The recorded Meet window closes after the call was seen over, or with no Meet call left | Recording stops as a normal end of the call, without a warning. |
| The recorded Meet window closes while the call goes on (for example the tab dragged into another window) | **Registrazione interrotta** in the recap, and a new recording starts in a new folder. |
| Free disk space drops below 1 GB | Recording stops on its own while the file can still be closed. |
| The capture fails (the stream stops, the writer fails) | A new recording starts in a new folder, without asking again. After 3 failures in a row, the app waits for the call to end. |
| The permission is missing or the disk is full | No retry until the call ends. |

Only Chrome is watched: any app whose bundle id starts with `com.google.Chrome`. A Meet call in Safari, Firefox or another browser is not detected.

To change what counts as a Meet title, see [Settings](settings.md#title-pattern).

## The question before recording

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/ask-dark.png">
  <img alt="The floating question at the top of the screen: Call rilevata: Orbit Daily, with the Non registrare and Registra buttons" src="../images/ask-light.png" width="350">
</picture>

With **Avvio della registrazione** set to **Chiedi ogni volta**, a call found is a question, asked in four places at once:

- a small floating panel at the top of the screen, the same kind as the pill: **Call rilevata: Orbit Daily** (Call detected) with **Non registrare** (Don't record) and **Registra** (Record). It always appears, whatever **Pannello durante la registrazione** says in [Settings](settings.md). It never takes the keyboard from the app you are in, and you can drag it. Its **×** hides it for the rest of the call; **Mostra pannello** in the popover brings it back;
- a notification **Call rilevata** with the same two actions;
- the popover, which shows the call with the same two buttons;
- the menu bar icon, which shows a plus in an outlined circle until you answer.

| Answer | What happens |
|---|---|
| **Registra**, from any of the three | Recording starts as in automatic mode. The question and the notification go away. With **Pannello durante la registrazione** off, the panel stays for about 3 seconds as a confirmation: a red dot, **Registrazione avviata** and the running time. If the recording does not start, it shows the reason instead. With the setting on, the pill takes its place. |
| **Non registrare** | Nothing is recorded and nothing is written to `~/Movies/Meet`. The panel and the notification go away; the popover keeps **Non registrata** (Not recorded) with **Registra questa call** (Record this call) until the call ends. |
| No answer | Nothing is recorded. The question stays while the call lasts, so a late **Registra** still works. |
| The call ends (20 seconds out of the call) | The question goes away. The next call asks again. |

Before **Registra** the app captures neither the screen nor the microphone: it only reads the list of windows and which apps use audio, as it does to notice the call.

## The end of a call

When you have been out of the call for 8 seconds while recording, the app does not stop on its own. A floating panel, the same kind as **Call rilevata**, asks **La call sembra finita** (The call seems over), with **Chiudo la registrazione tra 10 s** (Closing the recording in 10 s) counting down and two buttons, **Continua a registrare** (Keep recording) and **Chiudi ora** (Close now). It always appears, whatever **Pannello durante la registrazione** says. Recording goes on while it asks.

| Answer | What happens |
|---|---|
| No answer for 10 seconds | Recording stops as a normal end of the call. |
| **Chiudi ora** | The same, at once. |
| **Continua a registrare** | Recording goes on. The question comes back only when you return to the call and leave it again, or after 30 more minutes with no call. |
| You are back in the call | The question goes away. |

With **Chiudi da sola dopo 10 secondi** off in [Settings](settings.md#recording-start), the panel says **Continuo a registrare finché non rispondi** (I keep recording until you answer) and waits. To protect the disk, a recording with no call and no answer still stops after 30 minutes.

**Ferma registrazione** in the popover, the notification or the pill still stops at once.

Closing the Meet window ends the capture of that window. When the app had already seen the call over, or no Meet call is left, that is a normal end and the recap shows no warning. When the window closes while the call goes on, for example because you dragged the Meet tab into another window, the recap says **Registrazione interrotta** and a new recording starts in a new folder: the capture of a window cannot move to another window.

## The menu bar icon

| Icon | Meaning |
|---|---|
| Minus in a circle | Waiting for Meet. |
| Plus in an outlined circle | A call was found and waits for **Registra** or **Non registrare**. |
| Plus on a filled disc and a timer | Recording; the timer is the call's length so far. |
| Spinning arc around a small minus | **Salvo gli ultimi file…** (Saving the last files): writing levels, keyframes and the WAV after the stop. |
| Blue number next to the icon | Calls whose video is still waiting for a decision. |

Click the icon to open the popover.

## The popover during a call

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/recording-dark.png">
  <img alt="The popover during a recording: call title and meeting code, elapsed time, Tu and Chiamata level meters, frame count and file size, the switch to record the presented screen, and the Stop button" src="../images/recording-light.png" width="400">
</picture>

- The call title from the Meet window, with the meeting code under it. Without a title, only the code.
- **Registrazione · 12:48**: recording, with the elapsed time.
- **Tu** and **Chiamata**: live levels of your microphone and of the call.
- **Solo la finestra di Meet** (Only the Meet window), with the keyframes saved so far and the video size.
- **Registra anche lo schermo che presento** (Also record the screen I present), <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>: see below.
- **Ferma registrazione**: stop now.

Under the card: **Ultimi 7 giorni** (Last 7 days), then **Apri cartella delle call** (Open calls folder), **Impostazioni…** (Settings…) and **Esci** (Quit).

## The notification

When recording starts, a notification says **Registrazione avviata** (Recording started) with the call's name and "solo la finestra di Meet". It has two actions:

- **Ferma** (Stop): stops this recording and keeps it.
- **Ferma e scarta** (Stop and discard): stops and deletes the whole call folder.

The notification is removed when the recording ends, and its actions act only on the recording that posted it.

## The pill

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/pill-dark.png">
  <img alt="The floating pill: red dot with the elapsed time, Tu and Chiamata meters, the Segna button and a stop button" src="../images/pill-light.png" width="350">
</picture>

While recording, a small floating pill shows the time, the two levels, **Segna** (Mark) and a stop button. It appears only when **Pannello durante la registrazione** is on in [Settings](settings.md); the setting is off by default. The question before the recording is not affected by it, and neither is the 3-second confirmation after **Registra** that replaces the pill while it stays hidden.

- The **×** at its end, or **Chiudi pannello** in its right-click menu, hides it for the rest of that call. While the pill is hidden, **Mostra pannello** in the popover's recording card shows it again. The next call follows the setting again.
- Double-click the pill, or right-click and choose **Riduci a un punto** (Shrink to a dot), to collapse it. Click the dot to bring it back.
- It hides when the recording ends.
- Before a recording, the same panel carries the question about the call (see [above](#the-question-before-recording)).

## Marks

Press **Segna** on the pill, or <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> from any app, to mark the current moment. With the pill hidden the mark is saved without a note. Otherwise the pill shows **Segnato a 12:48** (Marked at) and a field **Nota (facoltativa)** (Note, optional); press <kbd>Return</kbd> to save the note. Marks go to `markers.json` and appear as flags on the timeline of the notes window.

## The screen you present

Turn on **Registra anche lo schermo che presento**, or press <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>, to also take keyframes of your main display, without Meet Recorder's own windows. They are saved as still frames next to the Meet ones; nothing from the display goes into the video. Press the shortcut again to stop.

Both shortcuts are active only while a recording is in progress. If another app already owns one of them, it does nothing in Meet Recorder.

## What is recorded

- **Video:** the Meet window only, with the cursor, scaled to at most 1920 pixels on its long side, 10 frames per second, HEVC.
- **Audio:** two mono AAC tracks in the same `call.mp4`: track 1 `call` (what Chrome plays: the other people), track 2 `mic` (you). Meet Recorder's own sounds are left out.
- The MP4 is written in 10-second fragments, so if the recording is cut short the file is readable up to that point.

After the stop, during **Salvo gli ultimi file…**, the app writes the levels, the keyframes and contact sheets, who spoke when, and a 16 kHz WAV. The full list is in [Files and folders](files.md).

## Quitting during a call

**Esci** waits for the recording to close properly before the app quits. A notes run in progress is stopped and shows as interrupted after the next launch.
