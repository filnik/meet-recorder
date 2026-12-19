# After the call: the recap

When a recording ends, the call appears as a recap at the top of the popover. Its video starts as not saved, as if you had chosen **Don't save**: it stays in quarantine and you can still save it until its deletion date.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/recap-dark.png">
  <img alt="Foldfin pilot recap showing the video in quarantine, the selected notes project, two questions and the Make notes button" src="../images/recap-light.png" width="450">
</picture>

Enter one question per line before choosing **Make notes**. In the Foldfin example, the
[notes window](notes.md#the-notes-window) answers the questions about the pilot size and shipping criteria
with quotes linked to the recording.

## What the recap shows

- A thumbnail from the Meet window, the title (or the meeting code), the day and time span with the length, and the sizes: **Video**, **Audio** and the number of keyframes.
- **Recording stopped at HH:MM. The file is playable up to that point.**, when the recording stopped because of an error while the call went on. Closing the Meet window after the call is a normal end, without it.
- **Video**: keep the video or not. Click the thumbnail to watch it: a Quick Look preview opens in front of the popover, which stays open until you close the preview (<kbd>Esc</kbd> or the close button). The thumbnail is not clickable once the video is gone (deleted after the quarantine, or moved away from where the app saved it).
- **Notes**: choose a project and click **Make notes**. The project selects Claude Code or Codex CLI. See [Meeting notes](notes.md). Once they are ready, **Open notes** brings up the notes window and **Transcript** brings it up on the transcript, also after you closed it or relaunched the app.
- **Show in Finder** opens the call folder; **Minimize** moves the recap to **Last 7 days** and changes nothing else.

## Keep the video or not

| Choice | What happens |
|---|---|
| Nothing | The default: the video stays in quarantine and is deleted with its call folder when the quarantine ends. The row says **Not saved: deletes on Dec 14**, with **Save…** next to it until then. |
| **Save…** | A save panel opens in front of the other windows and of the popover, named like `2026-12-07 0945 Title.mp4`, in the last folder where a save succeeded. Choose the folder and the name, and the MP4 is moved out of the call folder, with a progress bar. The popover stays open while the panel is in front. |
| **Minimize** | The recap goes away; a video not saved stays not saved, until its deletion date. |

After **Save…** the row says **Saved in …** with **Show**, **Save…** to move it elsewhere, and **Don't save**. The choice is never final while the call folder exists: **Don't save** on a saved video moves it back into the call folder as `call.mp4` (in the background, with a progress bar) and returns it to quarantine, with the usual deletion date (at least a day away, so the file does not vanish at the next sweep). Saving never closes the recap. A saved video is never deleted by the app.

The panel is always the save panel, so a file already there is replaced only after you confirm it, and only once the new copy has arrived. Saving onto the file where the video already is does nothing.

The save panel opens first in the folder set in [Settings](settings.md) (`~/Documents/Call` by default), and after that in the last folder where a save succeeded.

### When the move fails

The row says **Couldn’t move the video** with the reason: the disk is full, the folder no longer exists, or the system's message. The video stays in quarantine. Choose **Choose another folder…** or **Retry**. When a video that was already saved cannot be moved again, the row stays **Saved in …**, with the file where it was, and shows the same message in red.

If **Don't save** cannot bring a saved video back into the call folder, the row says **Couldn’t return the video to the call folder** with the reason, and **Retry** repeats that restore. The video stays where it was saved.

## When the recap goes away

A recap stays in the popover, also after the video is saved and the notes are done, so you can still change the video choice. It goes away when you click **Minimize** (the call then stays in **Last 7 days**, where a click brings the recap back) or when its call folder is deleted. Recaps still open survive a relaunch of the app.

## Quarantine

Every call folder has a deletion date: the start of the call plus the quarantine days (7 by default, change them in [Settings](settings.md)). The app deletes call folders past their date when it launches and every 6 hours after that. It never deletes:

- the folder of the call being recorded;
- a video saved with **Save…**, wherever it is.

When a recording ends, and when you choose **Don't save** on a saved video, the date is set again from the current number of days, but never sooner than a day from now.

## Last 7 days

**Last 7 days** in the popover lists the calls that started in the last 7 days and have no open recap, newest first, with the day and when each will be deleted (for example, **deletes in 3 days**). Click one: its recap comes back to the top of the popover, with its video actions, and if the call has notes the notes window opens too.
