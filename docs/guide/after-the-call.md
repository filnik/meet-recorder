# After the call: the recap

When a recording ends, the call appears as a recap at the top of the popover, and the menu bar icon shows a blue number for each call whose video is still waiting for a decision.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/recap-dark.png">
  <img alt="A recap in the popover: thumbnail, title, time span and sizes; the Video row with Non salvare and Salva…; the Note row with a project picker, a question field and the Fai le note button" src="../images/recap-light.png" width="380">
</picture>

## What the recap shows

- **Da decidere** (To decide), while you have not chosen what to do with the video.
- A thumbnail from the Meet window, the title (or the meeting code), the day and time span with the length, and the sizes: **Video**, **Audio** and the number of keyframes.
- **Registrazione interrotta alle HH:MM — il file è leggibile fino a lì** (Recording interrupted at HH:MM — the file is readable up to there), when the recording stopped because of an error while the call went on. Closing the Meet window after the call is a normal end, without it.
- **Video**: keep the video or not. Click the thumbnail to watch it: a Quick Look preview opens in front of the popover, which stays open until you close the preview (<kbd>Esc</kbd> or the close button). The thumbnail is not clickable once the video is gone (deleted after the quarantine, or moved away from where the app saved it).
- **Note**: start the meeting notes (see [Meeting notes](notes.md)).
- **Mostra nel Finder** (Show in Finder) opens the call folder; **Chiudi** (Close) removes the recap.

## Keep the video or not

| Choice | What happens |
|---|---|
| **Salva…** (Save…) | A save panel opens in front of the other windows and of the popover, named like `2026-12-07 0945 Title.mp4`, in the last folder where a save succeeded. Choose the folder and the name, and the MP4 is moved out of the call folder, with a progress bar. The popover stays open while the panel is in front. |
| **Non salvare** (Don't save) | The video stays in quarantine and is deleted with its call folder when the quarantine ends. The row says **Non salvato: si cancella il 14 dic** (Not saved: deleted on 14 Dec), with **Salva…** next to it until then. |
| **Chiudi** without choosing | Same as **Non salvare**. |

After **Salva…** the row says **Salvato in …** (Saved in …) with **Mostra** (Show), **Salva…** to move it elsewhere, and **Non salvare**. The choice is never final while the call folder exists: **Non salvare** on a saved video moves it back into the call folder as `call.mp4` (in the background, with a progress bar) and returns it to quarantine, with the usual deletion date (at least a day away, so the file does not vanish at the next sweep). Saving never closes the recap. A saved video is never deleted by the app.

The panel is always the save panel, so a file already there is replaced only after you confirm it, and only once the new copy has arrived. Saving onto the file where the video already is does nothing.

Before you choose, the line under the buttons says until when the video stays: **Resta in quarantena fino al 14 dic, poi si cancella** (Stays in quarantine until 14 Dec, then it is deleted).

The save panel opens first in the folder set in [Settings](settings.md) (`~/Documents/Call` by default), and after that in the last folder where a save succeeded.

### When the move fails

The row says **Non sono riuscito a spostare il video** (I could not move the video) with the reason: the disk is full, the folder no longer exists, or the system's message. The video stays in quarantine. Choose **Scegli un'altra cartella…** (Choose another folder…) or **Riprova** (Try again). When a video that was already saved cannot be moved again, the row stays **Salvato in …**, with the file where it was, and shows the same message in red.

If **Non salvare** cannot bring a saved video back into the call folder, the row says **Non sono riuscito a rimettere il video nella cartella della call** with the reason, and **Riprova** (Try again) repeats that restore. The video stays where it was saved.

## When the recap goes away

A recap stays in the popover, also after the video is decided and the notes are done, so you can still change the video choice. It goes away when you click **Chiudi** (the call then stays in **Ultimi 7 giorni**) or when its call folder is deleted. Recaps still open survive a relaunch of the app.

## Quarantine

Every call folder has a deletion date: the start of the call plus the quarantine days (7 by default, change them in [Settings](settings.md)). The app deletes call folders past their date when it launches and every 6 hours after that. It never deletes:

- the folder of the call being recorded;
- a video saved with **Salva…**, wherever it is.

Choosing **Non salvare** or closing the recap sets the date again from the current number of days, but never sooner than a day from now.

## Last 7 days

**Ultimi 7 giorni** in the popover lists the calls that started in the last 7 days and have no open recap, newest first, with the day and when each will be deleted (**si cancella tra 3 giorni**, deleted in 3 days). Click one: its recap comes back to the top of the popover, with its video actions, and if the call has notes the notes window opens too.
