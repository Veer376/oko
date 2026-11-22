# Unified Host Events & Guided `wait_for(...)` Plan

This document specifies Oko's shared **host-event wakeup contract** (`<host_event>`) and its first producer: **interactive guided walkthroughs** via `wait_for(...)`. The same wakeup pipeline will later carry background command completions and scheduled triggers without inventing separate agent-invocation paths.

## 1. End-to-End Flow

```text
Turn N (Agent)
  say("Step 1: click New Project.")
  ring(x: 820, y: 120, w: 120, h: 42, label: "Step 1")
  cursor(x: 880, y: 141)
  wait_for(event: "click", region: [800, 105, 160, 72], id: "step_1", timeout: 30)
        │
        ▼
  OkoActionRouter ──► StageCoordinator ──► StagePacer
        │                                       │
        │ (1) Marks render on StageOverlay      │ (2) wait_for arms AFTER beat marks emit
        │     StaleWatch suppresses `.click`    ▼
        │     while `wait_for(click)` is armed  StageActionWatcher
        │                                         ├─ NSEvent global monitor (.leftMouseDown / .keyDown)
        │                                         ├─ NSWorkspace.didActivateApplicationNotification
        │                                         └─ AX focused-field poll (for "submit")
        │                                       │
        │          User clicks inside region ◄──┘ (or Esc / PTT / Stop cancels cleanly)
        │                     │
        │                     ▼
        │          Wait 280 ms (UI settles: menu/dialog/navigation finishes)
        │                     │
        │                     ▼
        │          Capture fresh DisplaySnapshot + WindowContext
        │          (same NativeWindowContext + NativeDisplayCapture path)
        │                     │
        │                     ▼
        │          HostEventDispatcher builds <host_event> envelope
        │          + submits via AgentCoordinator.submit(..., origin: .hostEvent(...))
        ▼
Turn N+1 (Agent)
  Receives <host_event kind="step_watch" ...> + fresh screenshot
  Clears Step 1 marks, narrates & draws Step 2 (or finishes walkthrough)
```

## 2. Unified `<host_event>` Wakeup Envelope

### Why `role: "user"` (not `system` / `developer`)
1. **Prompt cache stability:** Static `developer` instructions remain unchanged across turns so OpenAI/Codex prefix caching stays hot.
2. **Provider portability:** Every Responses API / harness backend accepts structured text + `localImage` attachments on `role: "user"` turns.
3. **Clear provenance:** Wrapping automated wakeups in `<host_event>` lets the model distinguish host-observed OS/background events from words spoken or typed by the user.

### Canonical Wire Format

```text
<host_event kind="step_watch" id="step_1" source="stage">
{"app":"com.google.Chrome","at":[862,138],"event":"click","status":"matched"}
</host_event>
```

Future producers reuse the exact same wrapper:
- **Background command:** `<host_event kind="command_finished" id="cmd_42" source="exec">{"exitCode":0,"summary":"Build succeeded"}</host_event>`
- **Scheduler:** `<host_event kind="schedule_fired" id="morning_brief" source="scheduler">{"title":"Morning check-in","scheduledAt":"2026-11-23T09:00:00+05:30"}</host_event>`

### Swift Ownership & UI Projection
- **`HostEventEnvelope` (`Sources/Agent/HostEventEnvelope.swift`):** Pure `Sendable` struct with `kind: HostEventKind` (`stepWatch`, `commandFinished`, `scheduleFired`), `id: String`, `source: String`, `summary: String` (human-readable UI label like `"Step 1 clicked"`), `speakResponse: Bool`, and `payload: [String: JSONValue]`.
- **`AgentSubmissionOrigin` (`Sources/Agent/AgentConversationContent.swift`):** Add `.hostEvent(HostEventOrigin)` carrying `id: UUID`, `kind: HostEventKind`, `summary: String`, and `speakResponse: Bool`.
  - **Timeline & Notch UI:** Project `.hostEvent` user rows as compact muted system chips (`summary`, e.g., *"Step 1 clicked"*) rather than raw `<host_event>` JSON user bubbles.
  - **Speech Policy (`ConversationSpeechPolicy`):** Allow automatic TTS narration on `.hostEvent` turns when `speakResponse == true` (true for guided steps started from voice; configurable for schedulers/background jobs), while still blocking if the mic is active or the user pressed Stop.

## 3. DSL Contract: `wait_for(...)`

Add `case waitFor = "wait_for"` to `OkoActionKind` (`category == .stage`).

```oko
wait_for(event: "click", region: [800, 105, 160, 72], id: "step_1", timeout: 30, label: "Click New Project")
wait_for(event: "app_switch", app: "com.apple.systempreferences", id: "step_2", timeout: 30)
wait_for(event: "key", keys: "cmd+k", id: "step_3", timeout: 20)
wait_for(event: "submit", id: "step_4", timeout: 45)
```

### Supported Events (v1)

| `event` | Required / Optional Args | Native macOS Observer | Match Condition |
| :--- | :--- | :--- | :--- |
| **`click`** | `region: [x, y, w, h]` (required, `0..1000`), `id`, `timeout?` | `NSEvent.addGlobalMonitorForEvents(.leftMouseDown)` | Click mapped into `DisplaySnapshot` `0..1000` coords falls inside `region` expanded by `24 pt` edge tolerance. |
| **`app_switch`** | `app?: "bundleID"`, `id`, `timeout?` | `NSWorkspace.didActivateApplicationNotification` | Frontmost non-Oko app changes (and matches `app` if specified). |
| **`key`** | `keys: "cmd+k"` (parsed via `KeyComboParser`), `id`, `timeout?` | `NSEvent.addGlobalMonitorForEvents(.keyDown)` | KeyCode + modifiers match `ParsedKeyCombo` (requires Accessibility). |
| **`submit`** | `id`, `timeout?` | `.keyDown` (`Return`) + focused AX value check | User presses `Return` in an editable field and `AXValue` clears/changes within `300 ms`. |

### Guardrails & Invariants
1. **Single active watcher:** At most one `wait_for` per turn; a second `wait_for` in the same turn is ignored, and starting a new turn, steering, pressing `Esc`, pressing PTT, or hitting Stop immediately disarms any active watcher.
2. **Arm after marks appear:** `StagePacer` queues `wait_for` behind the beat's visual marks so the user always sees the ring/cursor before the watcher starts listening.
3. **StaleWatch handoff:** While `wait_for(event: "click")` is armed, `ScreenPointerStaleWatch` ignores `.click` so clicking the target doesn't prematurely clear the stage; scroll `>= 72 pt`, Space change, or display reconfiguration still invalidate cleanly.
4. **Silent timeout (default `30s`, clamped `5...60s`):** On timeout, fade marks and disarm quietly without invoking the LLM.
5. **Off-target clicks:** Ignore the first stray click outside `region` (e.g., dismissing a tooltip). If the user clicks outside `region` twice while waiting, optionally emit `status: "missed"` with a fresh screenshot so Oko can course-correct — or wait cleanly until match/timeout (v1 starts with ignore-miss + `Esc` cancel to keep latency and token cost predictable).
6. **Generation fencing:** Every armed watcher captures a monotonically increasing `watchGeneration` and `conversationID`. After the `280 ms` settle delay and fresh context capture, `AppCoordinator` re-checks that the conversation, generation, and active state haven't changed before calling `agent.submit(...)`.

## 4. Implementation Slices

1. **Slice 1 — Unified Host-Event Wakeup Pipeline:**
   - Add `HostEventEnvelope` (`Sources/Agent/HostEventEnvelope.swift`).
   - Extend `AgentSubmissionOrigin` with `.hostEvent(...)` and update `ConversationSpeechPolicy` + timeline chip projection in `SidePanelView` / `IslandConversationProjection`.
   - Add `AppCoordinator.dispatchHostEvent(_:captureScreen:)` with settle delay + fresh `NativeWindowContext(displayCapture: NativeDisplayCapture())` capture + generation fencing.
   - Unit tests for envelope formatting, speech policy gating, and timeline projection.
2. **Slice 2 — `wait_for(...)` & `StageActionWatcher`:**
   - Add `OkoActionKind.waitFor` and `StageMark.waitFor(StageWaitSpec)` in `StagePacer.swift`.
   - Build protocol-backed `StageActionWatcher` (`Sources/Stage/StageActionWatcher.swift`) with `click`, `app_switch`, `key`, and `submit` monitors, `Esc` cancel, and timeout timer.
   - Coordinate `ScreenPointerStaleWatch` click suppression in `StageCoordinator` while `wait_for(click)` is armed.
   - Offline unit tests for region matching + tolerance, timeout silence, `Esc`/barge-in cancellation, and end-to-end router → pacer → watcher → host-event callback.
3. **Slice 3 — Prompts, Pill Status & Live Mac Verification:**
   - Document `wait_for(...)` and `<host_event>` handling rules in `Sources/Agent/prompts.md`.
   - Surface a subtle pill status cue (*"Waiting for Step 1 · Esc to cancel"*) while armed.
   - Build signed Debug `Oko.app`, verify `scripts/test-integration.sh automated`, and test a 2-step guided walkthrough live on macOS.
