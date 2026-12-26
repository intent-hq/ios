# ADR-0224: iOS voice dictation records first, then transcribes on the device

- Status: Accepted
- Recorded: 2026-12-26
- Applies to: `VoiceDictationController`, `VoiceRecorder`, `NemotronTranscriber`, `VoiceModelStore` (`Intent/Services/`), `VoiceDictationBar` and `MessageInputView` (`Intent/Views/Conversation/Composer/`)

## Context

The desktop app records a voice message, transcribes it after the user stops,
and inserts the text at the caret. The iOS app had no dictation of its own;
only visionOS did ([ADR-0094](0094-speech-dictation.md)), with live partial
results from the Speech framework. visionOS keeps that behavior.

## Decisions

### 1. The model is Nemotron Speech Streaming 0.6B through FluidAudio

Applies to: `NemotronTranscriber`

FluidAudio runs the int8 Core ML conversion on the Neural Engine. The 2240 ms
tier has the highest throughput, and its latency does not matter because the
text appears only after the recording stops. The model is English only.

FluidAudio logs decoded text at debug level, so its log level is raised to
`error`.

### 2. The model is downloaded on first use, after consent

Applies to: `VoiceModelStore`, `VoiceDictationController.Phase.confirmingDownload`

The model is about 610 MB, too large to put in the app bundle for users who
never dictate. The first tap asks before it downloads. The files are excluded
from device backup, and Settings can remove them.

A marker file is written only after the first successful load, so an interrupted
download is never treated as installed. Later loads read the local directory
directly. FluidAudio's recovery path is not used for them, because it deletes
and downloads the model again when a load fails.

FluidAudio reports the small support files as the first half of the download.
`overallProgress(_:)` maps them to the first 5 percent.

### 3. One phase enum drives the session

Applies to: `VoiceDictationController`

1. Each session owns its own `VoiceCapturing`, so a cancelled start cannot stop
   a newer recording.
2. A recording stops at 120 seconds and is discarded below 0.3 seconds, the
   same limits as the desktop app.
3. A phone call, the app entering the background, or the chat closing finishes
   the recording. It does not discard what the user already said.
4. A failed transcription keeps its audio in memory for Try again.
5. The transcript is merged into the draft as it is when the text arrives, so
   an edit made during transcription is kept. Dictation never sends.

### 4. Audio stays in memory

Applies to: `VoiceRecorder`, `NemotronTranscriber`

Audio is never written to disk or sent to a server. Half a second of silence is
added before transcription, so the streaming decoder can emit the last word.
The loaded model is released on a memory warning and when the app enters the
background; the next recording loads it while the user speaks.

### 5. Voice mode is a remembered composer mode

Applies to: `ComposerInputMode`, `VoiceDictationBar`

The microphone button starts a recording and switches the composer to a large
Talk button. The choice is remembered until the user taps the keyboard button.
The message field returns above the bar when there is a draft to review.

## Verification

`VoiceDictationUITests` covers the consent, recording, review, cancel and retry
flows with demo capture and transcription. The real microphone and model need a
physical device: the simulator has no Neural Engine.
