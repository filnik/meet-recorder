# After the call: the recap

When a recording ends, the call appears as a recap at the top of the popover, and the menu bar icon shows a blue number for each call still waiting for a decision.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/recap-dark.png">
  <img alt="A recap in the popover: thumbnail, title, time span and sizes; the Video row with Non salvare and Salva…; the Note row with a project picker, a question field and the Fai le note button" src="../images/recap-light.png" width="380">
</picture>

## What the recap shows

- **Da decidere** (To decide), while you have not chosen what to do with the video.
- A thumbnail from the Meet window, the title (or the meeting code), the day and time span with the length, and the sizes: **Video**, **Audio** and the number of keyframes.
- **Registrazione interrotta alle HH:MM — il file è leggibile fino a lì** (Recording interrupted at HH:MM — the file is readable up to there), when the recording stopped because of an error.
- **Video**: keep the video or not.
- **Note**: start the meeting notes (see [Meeting notes](notes.md)).
- **Mostra nel Finder** (Show in Finder) opens the call folder; **Chiudi** (Close) removes the recap.

## Keep the video or not

| Choice | What happens |
|---|---|
| **Salva…** (Save…) | A save panel opens with a name like `2026-12-07 0945 Title.mp4`. The MP4 is moved out of the call folder to the place you choose, with a progress bar. Once saved, the row says **Salvato in …** (Saved in …) with **Mostra** (Show). A saved video is never deleted by the app. |
| **Non salvare** (Don't save) | The video stays in quarantine and is deleted with its call folder when the quarantine ends. The two buttons give way to **Non salvato: si cancella il 14 dic** (Not saved: deleted on 14 Dec), and **Salva…** stays next to it until then, in case you change your mind. |
| **Chiudi** without choosing | Same as **Non salvare**. |

Before you choose, the line under the buttons says until when the video stays: **Resta in quarantena fino al 14 dic, poi si cancella** (Stays in quarantine until 14 Dec, then it is deleted).

The save panel opens first in the folder set in [Settings](settings.md) (`~/Documents/Call` by default), and after that in the last folder you used.

### When the move fails

The row says **Non sono riuscito a spostare il video** (I could not move the video) with the reason: the disk is full, the folder no longer exists, or the system's message. The video stays in quarantine. Choose **Scegli un'altra cartella…** (Choose another folder…) or **Riprova** (Try again).

## When the recap goes away

A recap leaves the popover on its own once the video is decided (saved, or not saved) and the notes are done. Click **Chiudi** to remove it earlier. Recaps still open survive a relaunch of the app.

## Quarantine

Every call folder has a deletion date: the start of the call plus the quarantine days (7 by default, change them in [Settings](settings.md)). The app deletes call folders past their date when it launches and every 6 hours after that. It never deletes:

- the folder of the call being recorded;
- a video saved with **Salva…**, wherever it is.

Choosing **Non salvare** or closing the recap sets the date again from the current number of days.

## Last 7 days

**Ultimi 7 giorni** in the popover lists the calls that started in the last 7 days and have no open recap, newest first, with the day and when each will be deleted (**si cancella tra 3 giorni**, deleted in 3 days). Click one:

- if it has notes, the notes window opens;
- otherwise its recap comes back to the top of the popover.
