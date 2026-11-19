# Mac Voice Companion — Project Notes

## Development credentials

- **First place to check for API keys:** `~/.config/projects/.env`, including the ElevenLabs key. Reuse existing development credentials before requesting new ones; never print, log, or commit secret values.

## Microphone reliability (2026-10-11)

- **Observed:** Permission denials followed by successful recordings; three `microphoneInterrupted` events occurred despite authorization.
- **Unconfirmed causes:** Different signing identities (Xcode development vs ad-hoc test builds) may explain permission prompts. `AVAudioEngineConfigurationChange` currently ends capture without recovery.
- **Follow-up:** Keep signing consistent; distinguish permission failures from audio interruptions; log input-device changes and attempt safe recovery. See `Sources/Voice/Capture/MicrophoneCapture.swift` and `~/Library/Application Support/MacVoiceCompanion/Diagnostics/interactions.jsonl`.

## Integration testing (2026-10-11)

- **Implemented:** Automated Gemini/Groq → Codex lifecycle tests, native panel tests, and simulated macOS session-event tests. Run via `scripts/test-integration.sh`.
- **Verified:** 112 tests executed, 0 failures, 2 intentional skips; Release build passed.
- **Still unverified:** Real microphone device changes, physical sleep/wake, cross-display pointer behavior, and consistently signed-app permission handling. See `docs/INTEGRATION_TESTING.md`.

## Conversation ownership (2026-10-14)

- `AppCoordinator` owns hidden/compact/expanded presentation and the eight-second idle deadline. Native compact pointer policy protects approach/hover/selection/previews and requests dismissal through that owner. `CodexAgentCoordinator` owns accepted submissions, immutable voice/composer origins, queue and timeline; views do not own runtime work.
- Opening composition captures nothing. Voice captures its original external window before presentation; an already expanded composer contributes its bound draft and explicit context separately. Scene/attachment leases transfer once, including recovery after import failure.
- Narration follows submission origin: automatic streaming for current voice invocations, manual playback for typed requests. Presentation changes do not change this policy; new holds supersede narration.
- New chats use Scratch, older chats retain folders, and message editing is absent. Total turn timing prefers server duration with a monotonic dispatch-to-terminal fallback, excluding queue and preparation. Automated evidence and separate signed acceptance are maintained in `docs/history/ui/SIDE_PANEL.md`; fixture passes do not establish the reported slash freeze's cause.

## Computer control (2026-10-15)

- Companion owns the authenticated Unix socket, run leases, serial native execution and operation-ID recovery journal. The bundled CLI only forwards JSON; no helper app/MCP server was added. Stop/reset/conversation changes revoke mutations synchronously.
- The bundled `companion-computer-use` skill is registered through `skills/extraRoots/set`; installed App Server 0.157.0 accepted the request and discovered it in an isolated temporary home. Runtime paths/policy accompany each executed turn. Queued requests retain their accepted foreground policy.
- Background is the default. Public AX/edit and targeted event interfaces compile; native Notes/TextEdit/Settings/Chrome compatibility, TCC attribution, pixels and formatted paste remain unverified. Raw screenshot-coordinate clicks require a model+OS acceptance report; private routing defaults off. See `docs/computer-use/COMPUTER_CONTROL.md` and `notes.md`.

## Native controller acceptance (2026-10-16)

- Actual composer/App Server/bundled skill/CLI path was exercised in one development-signed Companion instance after explicitly authorized duplicate-process cleanup and relaunch. Readiness, recorded-result recovery, wrong-token/foreground-policy refusal and real Stop revocation passed. No sample note was created and no existing note was edited by the controller.
- Stage Manager was enabled. Notes capture produced a 200x254 tilted thumbnail; native AX geometry did not match compositor geometry. Settings provided a decisive title match with AX bounds `[240,84,740,668]` versus Quartz `[-139,315,123,111]`. Layer-zero Quartz surfaces cannot currently serve as reliable native-window identities. AX-only failures now preserve the underlying mismatch details.
- Keep native semantic-window discovery separate from visual-surface mapping in the next design; do not relax target checks using untested title/size fallbacks. Actual action/paste/coordinate compatibility is unaccepted. Separate Chrome caller-path and Xcode target-change refusals remain unresolved. See `docs/history/computer-use/COMPUTER_CONTROL_NATIVE_ACCEPTANCE.md`.


## Retained AX window correction (2026-10-16)

- Semantic discovery now enumerates native AX windows and retains run-bound opaque handles. Validation checks process generation, live AX-window membership, title/bounds and element fingerprints independently of Quartz surfaces. New runs discard the prior window registry; snapshots remain run-bound and expire after 30 seconds.
- Signed production App Server/skill/CLI trials now obtained complete Notes/Chrome AX trees and partial Settings evidence. Background Notes New Note and direct replacement succeeded; fresh readback and an independent read-only helper inspection verified the disposable title/body. Missing AXValue is unknown unless explicit AXNumberOfCharacters=0 proves empty. Foreground/pointer samples were unchanged; unrelated editing destination was unknown.
- Optional private `_AXUIElementGetWindow` read association is independently gated off by default. Native trial found the exact ID still captures Notes' 200x254 Stage Manager thumbnail; it does not fix rendering. Final signed guard refuses transformed AX/Quartz geometry while preserving AX and successfully captured Chrome afterward. BG AXRaise is refused before dispatch. Private event routing and model coordinates remain gated. See the current native acceptance report for trial evidence and unsupported cases.
- Exact Quartz validation now searches the complete catalogue if optionIncludingWindow omits the requested live ID; identity/owner/bounds/title checks remain strict. Automated integration: 246 tests passed. No native claim is made for untested event/paste/off-Space/multi-display combinations.


## Additional native verification and history paging (2026-10-16)

- Same-title TextEdit sibling windows were identified from fixture contents. Companion edited only A through its retained handle; timestamp-checked post-edit snapshots verified A's exact new content and B unchanged. The identical request/operation ID returned the original verified reply. Foreground, pointer and unrelated input destination samples were unchanged. An app-wide menu targeting A while B was keyboard window refused receiver_unproven with zero dispatch.
- Heavy trials exposed a 2,690,782-byte full-history response against the 2 MiB line framer. The installed 0.157.0 schema/live public handshake supports metadata-only thread/read, paged thread/turns/list and thread/items/list, and excludeTurns=true on resume. Both paths are implemented; each page checks cancellation/connection ownership, cycles and item/turn identity. No historical tools replay and no framer bound increase. A single oversized item remains a limit.
- Final same-identity signed relaunch restored the original conversation and completed a real read-only follow-up. CLI readiness confirmed all experimental, foreground and coordinate flags false; public Notes AX returned 277 nodes with no error/truncation. Native images remain partial (Stage Manager transformed surfaces refused; ordinary Chrome full capture verified).
- 49 focused client/protocol checks passed. Final automated integration: 256 executed, 255 passed; the previously recorded one-pixel compact-panel assertion repeated in its focused rerun. Do not report the full suite as green. See docs/history/computer-use/COMPUTER_CONTROL_NATIVE_ACCEPTANCE.md and notes.md for limitations/evidence.


## Notch and single-panel candidate (23 October 2026; installed worktree candidate)

- The `notch-panel-redesign` worktree replaces the cursor pill/compact chat with repo-local MVCIsland activity UI and one retained `SidePanelController` window. The authorized signed candidate is installed; the main checkout is preserved. Current source contract and acceptance status: `docs/ui/NOTCH_PANEL.md`.
- `CompanionIslandModel` projects existing service state. `CodexAgentDisplay.submissionIdentity` follows the running submission rather than the latest queued request; voice retains invocation identity through handoff. Existing narration/timeline observers remain canonical.
- Settings is a sheet over the same native editor and transcript scroll view. Voice binds a visible composer at press, while Settings preserves its hidden draft and submits voice separately. Native tests verify reading offset, editor/scroll identity and limits across Settings/hide cycles.
- AppKit owns panel bounds/limits through a content container; direct hosting-view installation was observed resetting native limits on later layout. Island timers/callbacks are generation checked; both notch/native dependency and notchless dismissal release hosted resources.
- Portable tokens live in `Design/tokens.json`; deterministic generation emits native constants and CSS variables, checked by the integration runner. Named high-contrast/native fixture rendering is distinct from actual OS accessibility-mode and signed hardware acceptance.


- Hover follow-up (23 October): keep DNK’s native host coordinate space fixed throughout its SwiftUI morph. Geometry callbacks that resized/recentered NSPanel reproduced the leftward/thin-bar flicker. AppKit root-container ownership also prevents NSHostingView intrinsic constraints from shrinking that window. Measure the visible shape CGRect for hover/input separately; its target-layout bounds do not prove compositor-time click hit testing. Native regression and physical recording evidence: evaluations/evidence/notch-panel/NOTCH_HOVER_FLICKER.md.


## Computer-use ownership contract (26 October 2026)

- Installed computer use permits one MCP connection; connection registration and active execution are distinct lifetimes. Normal verified disconnection transfers access. A missing PID alone never retires a same-boot reservation.
- Each request owns an exact desktop acquisition handle. Stop/reset/shutdown join its admission and cleanup; refused or stale callbacks cannot release newer ownership. Host-begin acknowledgement loss remains fenced, while trusted pre-begin startup refusal does not create local turn ownership. Current source and rollout evidence: `docs/history/computer-use/COMPANION_OWNERSHIP_REPAIR_2026-10-26.md`.
