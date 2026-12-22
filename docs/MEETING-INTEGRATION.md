# Meeting transcription integration

## Runtime path

1. The meeting pane in the Prosio menu bar starts a dedicated `MeetingRecorder`. The microphone is written to `microphone.caf`; ScreenCaptureKit writes system sound to `system.m4a` when screen recording permission is granted. Losing system capture leaves the microphone track intact.
2. Two Apple `SpeechTranscriber` progressive sessions receive copied PCM frames and display provisional captions separately by source. They do not become the saved transcript.
3. Stop closes the audio writers first. `MeetingProcessor` then makes a final Apple pass over both files and runs FluidAudio diarization. Each utterance keeps its source track and source-local speaker ID. Ambiguous speaker overlaps remain unlabeled.
4. `MeetingStore` writes a manifest atomically under `~/Library/Application Support/Prosio/Meetings/<UUID>/`. It retains the raw tracks, Apple/FluidAudio draft, and a distinct optional Soniox version. The library can reopen interrupted sessions and retry processing from saved files.
5. With cloud enhancement enabled and a personal Soniox key configured, the Mac exports a mixed M4A and uploads it directly to Soniox. The local draft stays available if enhancement fails.

## Build and configuration

Run `scripts/bootstrap-fluidaudio.sh` once before generating the Xcode project. It fetches FluidAudio at a verified pinned commit into an ignored local checkout. Then run `xcodegen generate` and build the `Prosio` scheme. FluidAudio's speaker models download on first use into its user cache.

Configure the optional Soniox key in Settings → Cloud. No Prosio account or hosted infrastructure is required.

## Verification completed in this workspace

- `swift build --package-path Packages/ProsioKit --target ProsioMeeting`
- Prosio Xcode Debug build
- `MeetingStoreTests`: interrupted manifest and recorded audio remain discoverable
- `MeetingCloudAudioTests`: two staggered tracks export to one nonempty M4A

## Validation still required before shipping

Test direct Soniox uploads with consented recordings and a user-provided key. Check that failed jobs leave local audio and drafts available.
