# Privacy

Recording and transcription happen on your Mac. Meet Recorder stores video, separate audio tracks, keyframes and other call files in `~/Movies/Meet/`. Event logs in `~/Library/Logs/MeetRecorder/` can contain meeting titles and error details. The notes log can contain call excerpts. Saved videos and notes placed into a project live in the folders you choose. See [Files and folders](files.md) for retention and locations.

## When the app uses the network

| When | Destination and data |
|---|---|
| A release build checks for updates automatically or through **Controlla aggiornamenti…** | Sparkle requests the appcast at `github.com`. It can download the DMG from GitHub Releases when you install an update. System profiling is disabled. Change automatic checks in **Impostazioni… → Generali**. |
| **Prepara le note** downloads the transcription and voice detection models, or local notes preparation needs a missing model | The default model URLs are on `huggingface.co`. These requests download model files without sending call content. A custom `CALL_NOTES_VAD_URL` changes the VAD download destination. |
| **Fai le note** reaches the writing step, or you run or resume notes in a terminal | Claude Code sends the transcript, your questions and context it reads, such as project files or keyframes, to Anthropic. Codex CLI sends the transcript, questions and the call or project context it reads to OpenAI. Each CLI uses the chosen account and its provider's data terms. The default pipeline transcribes the audio locally and gives the engine the prepared transcript and context. |

Meet Recorder has no telemetry. The setup screen checks account readiness. It offers install and sign-in commands for you to run. The Claude Code install command points to `claude.ai`. Custom Claude rules and a configured ticket-board command can add requests during a notes run. Interactive sessions can use the tools and data access configured for that account. The [notes guide](notes.md) describes the default headless runs and interactive continuation.

## Other people in the call

Meet Recorder shows its prompts and controls on your Mac. It does not notify other participants. Recording a call may require their consent depending on where the participants are. Tell people you plan to record and ask for their consent.
