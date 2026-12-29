# Recording a call

Meet Recorder watches Chrome and notices when you are in a Meet call. By default it then asks whether to record it, and captures nothing until you answer **Record**. In [Settings](settings.md#recording-start) you can make it record on its own instead.

Every recording is in one of two modes, **Normal** or **Discreet**: see [Normal and Discreet](#normal-and-discreet).

## When it starts and stops

Every 2 seconds the app reads the list of Chrome windows and which processes are using audio. You are "in a call" when both are true:

- a Chrome window has a title that looks like Meet (for example `Meet - Weekly sync` or `Meet – abc-defg-hij`);
- a Chrome process is using the microphone input.

| Event | What happens |
|---|---|
| In a call for 1 second | **Ask every time**, the default: the app asks whether to record, see [below](#the-question-before-recording). The question costs nothing, so it comes quickly: the window list is still read every 2 seconds, and a call just found is decided again from that reading after a second, without waiting for the next one. |
| In a call for 5 seconds | **Automatic**: recording starts in a new call folder. |
| You press **Record** | Recording starts in a new call folder. |
| Out of the call for 8 seconds while recording | The app asks whether to stop, and goes on recording while it asks: see [The end of a call](#the-end-of-a-call). With automatic closing on, recording stops 10 seconds later and the last files are written. |
| Out of the call for 20 seconds while a question waits | The question goes away. |
| You switch the Meet tab to another tab, Chrome still holds the microphone | Recording goes on. Keyframes pause while the window does not show Meet, and the gap is noted in `meta.json`. |
| You move the Meet tab into another window, and the old window stays open | The same recording goes on with the new window, within about 2 seconds. |
| You present your screen or a window | The video shows what you present until you stop: see [The screen or window you present](#the-screen-or-window-you-present). |
| You click **Stop recording** | Recording stops. No new recording starts until the call has been over for 20 seconds. |
| The recorded Meet window closes after the call was seen over, or with no Meet call left | Recording stops as a normal end of the call, without a warning. |
| The recorded Meet window closes while the call goes on (for example its only tab dragged into another window) | **Recording stopped** in the recap, and a new recording starts in a new folder. |
| Free disk space drops below 1 GB | Recording stops on its own while the file can still be closed. |
| The capture fails (the stream stops, the writer fails) | A new recording starts in a new folder, without asking again. After 3 failures in a row, the app waits for the call to end. |
| The permission is missing or the disk is full | No retry until the call ends. |

Only Chrome is watched: any app whose bundle id starts with `com.google.Chrome`. A Meet call in Safari, Firefox or another browser is not detected.

To change what counts as a Meet title, see [Settings](settings.md#title-pattern).

## The question before recording

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/ask-dark.png">
  <img alt="The floating question at the top of the screen: Call detected: Foldfin pilot review, with the Don't record and Record buttons" src="../images/ask-light.png" width="350">
</picture>

With **Recording start** set to **Ask every time**, a call found is a question, asked in four places at once:

- a small floating panel at the top of the screen, the same kind as the pill: **Call detected: Foldfin pilot review** with **Don't record** and **Record**. It always appears, whatever **Panel while recording** says in [Settings](settings.md). It never takes the keyboard from the app you are in, and you can drag it. Its **×** hides it for the rest of the call; **Show panel** in the popover brings it back;
- a notification **Call detected** with the same two actions;
- the popover, which shows the call with the same two buttons;
- the menu bar icon, which shows a pulsing red ring until you answer (in Discreet it stays a minus).

The eye button next to **Record** picks the mode of this recording: an open eye for Normal, a crossed-out eye for Discreet. It starts on the default mode from [Settings](settings.md#recording-start), or on the mode remembered for this meeting. In Discreet the panel has no red: **Record** is white with a plus.

| Answer | What happens |
|---|---|
| **Record**, from any of the three | Recording starts as in automatic mode, in the mode the eye shows. The question and the notification go away. In Normal with **Panel while recording** off, the panel stays for about 3 seconds as a confirmation: a red dot, **Recording started** and the running time; with the setting on, the pill takes its place. In Discreet nothing is shown. If the recording does not start, the panel shows the reason instead, in both modes. |
| **Don't record** | Nothing is recorded and nothing is written to `~/Movies/Meet`. The panel and the notification go away; the popover keeps **Not recorded** with **Record this call** until the call ends. |
| No answer | Nothing is recorded. The question stays while the call lasts, so a late **Record** still works. |
| The call ends (20 seconds out of the call) | The question goes away. The next call asks again. |

Before **Record** the app captures neither the screen nor the microphone: it only reads the list of windows and which apps use audio, as it does to notice the call, and the system log for [what you present](#the-screen-or-window-you-present), unless that is turned off.

## The end of a call

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/pill-end-dark.png">
  <img alt="The floating end-of-call prompt with a countdown, Keep recording and Close now" src="../images/pill-end-light.png" width="500">
</picture>

When you have been out of the call for 8 seconds while recording, the app does not stop on its own. A floating panel, the same kind as **Call detected**, asks **Has the call ended?**, with **Closing the recording in 10 s** counting down, a ring that drains with it, and two buttons, **Keep recording** and **Close now**. It always appears, in both modes and whatever **Panel while recording** says; in Discreet it has no red. Recording goes on while it asks.

| Answer | What happens |
|---|---|
| No answer for 10 seconds | Recording stops as a normal end of the call. |
| **Close now** | The same, at once. |
| **Keep recording** | Recording goes on. The question comes back only when you return to the call and leave it again, or after 30 more minutes with no call. |
| You are back in the call | The question goes away. |

With **Close after 10 seconds** off in [Settings](settings.md#recording-start), the panel has no ring, says **Recording continues until you choose** and waits. To protect the disk, a recording with no call and no answer still stops after 30 minutes.

**Stop recording** in the popover, the notification or the pill still stops at once.

Closing the Meet window ends the capture of that window. When the app had already seen the call over, or no Meet call is left, that is a normal end and the recap shows no warning. When the window closes while the call goes on, for example because you dragged its only tab into another window, the recap says **Recording stopped** and a new recording starts in a new folder: the capture ends with its window.

## Normal and Discreet

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/modes-dark.png">
  <img alt="The menu bar icon in each state, Normal on the left and Discreet on the right: an empty ring or a minus while waiting, a red ring or a minus when a call is found, a ring with a red dot and 12:48 or a plus while recording, a spinner arc or a plus while saving" src="../images/modes-light.png" width="332">
</picture>

Both modes record the same files. They differ in what shows on screen while you record:

| | Normal | Discreet |
|---|---|---|
| Menu bar | Recorder mark, red while a call is found, running time while recording | Only a minus (waiting, call found) or a plus (recording, saving), in the menu bar's own colour |
| **Recording started** notification | Yes | No |
| 3-second confirmation after **Record** | Yes, when the pill is off | No |
| Recording pill | As set in [Settings](settings.md#recording-start) | Never, even with the setting on |
| **Call detected** and **Has the call ended?** | Yes | Yes, without red |
| **Recording didn’t start…** and other errors | Yes | Yes, the same |
| Popover | Everything, with the mode tag | Everything, with the mode tag |

macOS shows its own screen recording indicator in both modes.

The mode of a recording comes from, in order: the eye on the question, the mode remembered for the meeting, the default in [Settings](settings.md#recording-start). A recording that starts on its own (**Automatic**) takes the remembered mode, else the default.

While recording you can switch at any time with the **Discreet** switch in the popover or <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd> from any app. The menu bar changes at once; back in Normal the timer shows the time since the start of the call. Switching to Discreet takes down the start notification and hides the pill; switching back brings the pill back if its setting is on, without a new notification.

### Remembering a meeting

**Remember for this meeting**, under the **Discreet** switch, remembers the mode in use for this meeting: its next question starts with the eye on that mode. Next to the checkbox the popover shows what the meeting is remembered by:

- the Meet code (`abc-defg-hij`) when the window title has one;
- otherwise the meeting name as Meet shows it, in quotes. Names are compared ignoring case, accents and extra spaces.

A call whose title has neither, only "Meet", cannot be remembered and the checkbox is not shown. While the box is ticked, the switch and the shortcut update the remembered mode too. Clearing the box forgets the meeting. The list is in [Settings](settings.md#remembered-meetings).

## The menu bar icon

| Normal | Discreet | Meaning |
|---|---|---|
| Empty ring | Minus in a circle | Waiting for Meet. |
| Red ring that pulses (steady with Reduce Motion) | Minus in a circle | A call was found and waits for **Record** or **Don't record**. After **Don't record** the icon goes back to waiting. |
| Ring with a red dot, and a timer | Plus in a circle | Recording; the timer is the call's length so far. |
| Spinner arc | Plus in a circle | **Saving final files…**: writing levels, keyframes and the WAV after the stop. |

Click the icon to open the popover.

## The popover during a call

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/recording-dark.png">
  <img alt="The popover during a recording: call title and meeting code, elapsed time with the Normal tag, You and Call level meters, frame count and file size, the Discreet switch, the Remember for this meeting checkbox with the meeting code, the switch to record what you present, and the Stop button" src="../images/recording-light.png" width="400">
</picture>

- The call title from the Meet window, with the meeting code under it. Without a title, only the code.
- **Recording · 12:48**: recording, with the elapsed time, and the mode tag **Normal** or **Discreet**.
- **You** and **Call**: live levels of your microphone and of the call.
- **Meet and what you present** (**Meet window only** with the switch below off), with the keyframes saved so far and the video size.
- **Discreet**, <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd>: switches the mode of this recording, see [above](#normal-and-discreet).
- **Remember for this meeting**: see [Remembering a meeting](#remembering-a-meeting).
- **Also capture the screen or window I present**, <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>: see below.
- **Stop recording**: stop now.

Under the card, the row of the call that just ended, if any. The other calls are in the **Recordings** tab: see [After the call](after-the-call.md#the-recordings-tab).

The bar at the bottom is always visible: a folder button that opens the calls folder, a button that checks for updates, **Settings…** (<kbd>⌘</kbd><kbd>,</kbd>) and **Quit** (<kbd>⌘</kbd><kbd>Q</kbd>). The shortcuts work while the popover is open. In a local build the update button is off, and its tooltip says why.

## The notification

When recording starts in Normal, a notification says **Recording started** with the call's name and “Meet and what you present”, or “Meet window only” when that is off. It has two actions:

- **Stop**: stops this recording and keeps it.
- **Stop and discard**: stops and deletes the whole call folder.

The notification is removed when the recording ends or switches to Discreet, and its actions act only on the recording that posted it. A recording in Discreet posts none.

## The pill

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../images/pill-dark.png">
  <img alt="The floating pill: red dot with the elapsed time, You and Call meters, the Mark button and a stop button" src="../images/pill-light.png" width="350">
</picture>

While recording in Normal, a small floating pill shows the time, the two levels, **Mark** and a stop button. It appears only when **Panel while recording** is on in [Settings](settings.md); the setting is off by default. In Discreet it never appears, and the popover does not offer **Show panel**. The question before the recording is not affected by it, and neither is the 3-second confirmation after **Record** that replaces the pill while it stays hidden.

- The **×** at its end, or **Close panel** in its right-click menu, hides it for the rest of that call. While the pill is hidden, **Show panel** in the popover's recording card shows it again. The next call follows the setting again.
- Double-click the pill, or right-click and choose **Collapse to a dot**, to collapse it. Click the dot to bring it back.
- It hides when the recording ends.
- Before a recording, the same panel carries the question about the call (see [above](#the-question-before-recording)).

## Marks

Press **Mark** on the pill, or <kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd> from any app, to mark the current moment. With the pill hidden the mark is saved without a note. Otherwise the pill shows **Marked at 12:48** and a field **Note (optional)**; press <kbd>Return</kbd> to save the note. Marks go to `markers.json` and appear as flags on the timeline of the notes window.

## The screen or window you present

While you present your entire screen or a window in Meet, the video shows it instead of the Meet window, and keyframes are taken of it too. This is on by default. A display is recorded with everything that appears on it, notifications included; only Meet Recorder's own windows are left out. Of a window only that window is recorded. The audio does not change.

The app knows that you are presenting from the bar Chrome shows, "meet.google.com is sharing your screen", and which display or window it is from the system log, where macOS notes what Chrome captures. It reads the log from the moment it finds the call, while the question is still waiting, to the end of the call, or of the recording if that comes later: a share can start at any time, and what started earlier cannot be read later. It reads only the lines of macOS's capture service, `replayd`, and copies none of their text. What you present enters the video within about 2 seconds of the bar's appearance, and leaves it at the latest 4 seconds after the bar goes away. The stretches are listed in `meta.json`. When a keyframe of the Meet window and one of what you present fall in the same second, the second one is kept.

- **A window:** it enters the video only when the system log names it, and each share has one: if you change the window from the menu of macOS during the share, the new one is not recorded until you share again. When there is any doubt, for example because another site in Chrome captures something at the same time, the video stays on the Meet window until the next share. While the window is minimized the video shows Meet.
- **A tab:** the video stays on the Meet window.
- **A share that is already on:** a window enters the video only if its share starts while you are in the call with the switch on, also before the recording starts. Turning the switch off and on again leaves the window out until the next share.
- **If you stop the capture from the menu of macOS:** when you stop Meet Recorder's capture of what you present, the video stays on the Meet window until the next share.
- **Without the system log:** reading it takes an administrator account, and the wording can change with an update of macOS. A window is then never recorded. For an entire screen the app takes the largest display without the Meet window: if you present the one that also holds it, move the Meet window to the other one before you start. The bar is then recognised with Chrome in English, Italian, Spanish, Catalan, French, Portuguese, German, Dutch and Filipino; in another language the video stays on the Meet window.

To turn it off, use **Also capture the screen or window I present** in the popover or in [Settings](settings.md#recording-start), or press <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd>. The choice takes effect at once and is kept for the next calls.

The three shortcuts (<kbd>⌥</kbd><kbd>⌘</kbd><kbd>M</kbd>, <kbd>⌥</kbd><kbd>⌘</kbd><kbd>P</kbd> and <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌘</kbd><kbd>H</kbd>) are active only while a recording is in progress. If another app already owns one of them, it does nothing in Meet Recorder.

## What is recorded

- **Video:** the Meet window, and the screen or window you present while you present it, with the cursor, 10 frames per second, HEVC. Its size is the Meet window's at the start, at most 1920 pixels on the long side; what you present is scaled to fit it.
- **Audio:** two mono AAC tracks in the same `call.mp4`: track 1 `call` (what Chrome plays: the other people), track 2 `mic` (you). Meet Recorder's own sounds are left out.
- The MP4 is written in 10-second fragments, so if the recording is cut short the file is readable up to that point.

After the stop, during **Saving final files…**, the app writes the levels, the keyframes and contact sheets, who spoke when, and a 16 kHz WAV. The full list is in [Files and folders](files.md).

## Quitting during a call

**Quit** waits for the recording to close properly before the app quits. A notes run in progress is stopped and shows as interrupted after the next launch.
