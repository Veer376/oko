# Native Oko setup

On first launch the app pins setup to the notch or floating capsule. Close it to return to Oko; choose **Oko setup…** from the menu bar or **Set up Oko…** in Settings to resume. A completed setup can be replayed. Only the last step and the completed/skipped senses are stored in its checkpoint.

1. Wake animates the signature eyes and name. Reduce Motion suppresses the reveal animation.
2. Think uses the existing ChatGPT browser login, account and Codex model catalog. A known exhausted limit with zero credit blocks progression. Model visibility does not guarantee a future request will succeed.
3. Speak downloads missing model files for dictation and speech, shows bytes downloaded for the current pack, and checks both bundled workers before continuing. Cancel stops preparation, Retry reuses verified files, and Not now skips voice and the microphone test. See [local voice packaging](LOCAL_VOICE_PACKAGING.md).
4. Hear requests microphone access on explicit action, records a short local test, and shows its transcription without submitting an agent turn.
5. See requests Screen Recording. With permission, it reads and briefly outlines the front external window. It does not capture an image for setup.
6. Touch opens Accessibility settings. On request it checks the external selection, excluding protected fields, and shows the words in the card.
7. Keys uses the production shortcut and agent response path. If hearing was skipped, a question can be typed instead. Unlike the microphone test, this sends a real agent request.
8. Awake releases the pinned surface.

Release acceptance needs an Apple silicon Mac starting with no grants, a denied-and-retried grant, real account/voice workers, an interrupted download, a relaunch during Settings, and a notchless display. XCTest fixtures do not establish those results.
