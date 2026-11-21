# Oko Present — Quick Actions (`click`, `type_text`, `press_key`)

**Status:** Implementing v1 (`scroll` intentionally deferred)
**Prerequisite:** `point_on_screen` (`db6c795` on `main`)
**Scope:** Single-shot, cursor-telegraphed screen/input actions on top of the bare ```` ```oko ```` Call-Block Blueprint.

---

## 1. Design Principles

1. **Middle tier between Pointing and Full CUA**
   - Handles 1-shot voice reflexes (*"click New chat"*, *"press Cmd+K"*, *"type quarterly report here and hit enter"*) in ~250–400ms with zero extra LLM calls.
   - **Strict 1-action-per-turn cap** across all quick actions (`click`, `type_text`, `press_key`). Multi-step tasks that need to observe step 1 before deciding step 2 still go to full CUA.
2. **Keep the two-shape `oko` protocol**
   - Multiline content blocks (`insert_here`, `copy_to_clipboard`, `open`) remain raw blocks (zero escaping overhead for emails/prose).
   - Parameterized screen/input actions live in bare ```` ```oko ```` function calls.
3. **Telegraphed, interruptible, zero blind mutations**
   - Every coordinate-targeted action flies Oko's overlay cursor to `(x, y)` first (~180–220ms) before injecting any `CGEvent`.
   - **Pre-flight & mid-flight abort**: Reuse `DisplaySignatureVerifier` (window move >8pt, app/Space/display change rejects immediately) **plus** abort if the user moves the physical mouse (>10pt) or presses any key during flight.
   - **Explicit-intent guardrail**: Only inject input when the user explicitly asks Oko to perform the action; never auto-click committing/destructive actions (Send, Delete, Buy, Submit, Run) without explicit user command.
4. **Graceful Accessibility fallback**
   - If `AXIsProcessTrusted()` is false:
     - Coordinate actions (`click`, `type_text` with `x, y`) fall back to `point_on_screen` at the target with a brief note that Accessibility permission is needed to act directly.
     - Keyboard-only actions (`press_key`, bare `type_text`) reject cleanly with a ledger/diagnostic reason (`quickActionAccessibilityFallback`).

---

## 2. Call Surface (Bare ```` ```oko ```` Blueprint)

All coordinates use the existing `0...1000` normalized integer space over the active display (`(0,0)` top-left, `(1000,1000)` bottom-right).

```text
click(x: 180, y: 229, button: "left", label: "New chat")
type_text(text: "quarterly report", x: 420, y: 88, submit: true)
press_key(keys: "cmd+k")
```

### Parameter Contract

| Call | Required Args | Optional Args | Defaults & Validation |
| :--- | :--- | :--- | :--- |
| `click` | `x: Int`, `y: Int` | `button: String`, `label: String`, `id: String` | `x, y ∈ 0...1000`; `button ∈ {"left", "right", "double"}` (default `"left"`); `label` ≤ 48 chars |
| `type_text` | `text: String` | `x: Int`, `y: Int`, `submit: Bool`, `label: String`, `id: String` | Non-empty `text` (≤ 500 chars); if `x, y` provided, both must be valid `0...1000` (clicks to focus first); `submit` default `false` (presses Return after typing) |
| `press_key` | `keys: String` | `label: String` | Normalized combo like `"cmd+k"`, `"return"`, `"escape"`, `"cmd+shift+p"`, `"tab"`, `"space"`, `"up"`, `"down"`, `"left"`, `"right"`, `"delete"` |

---

## 3. Architecture & File Map

- `Sources/AgentBlocks/OkoCallParser.swift` — `OkoCallValue.boolValue`
- `Sources/Present/QuickActions/KeyComboParser.swift` — deterministic key combo parser → `(CGKeyCode, CGEventFlags)`
- `Sources/Present/QuickActions/NativeInputInjector.swift` — `InputInjecting` protocol + `NativeInputInjector` (`CGEvent` click/double-click/right-click, chunked Unicode typing + clipboard-restore paste for long/multiline text, key press)
- `Sources/Present/QuickActions/QuickActionCoordinator.swift` — shared per-turn 1-action cap, `DisplaySignatureVerifier` pre-flight + pre-injection re-check, interruptible flight, Accessibility fallback, `HostActionLedger` + `DiagnosticStore` reporting
- `Sources/Present/QuickActions/QuickActionHandlers.swift` — `ClickActionHandler`, `TypeTextActionHandler`, `PressKeyActionHandler`
- `Sources/Present/Point/ScreenPointerOverlayController.swift` — `performActionFlight(to:label:signature:mode:) async -> Bool` with physical mouse/key abort monitor & tap ripple (`TaillessDartShape` untouched)
- `Sources/HostActions/HostActionKind.swift`, `Sources/Presentation/IslandActivitySource.swift`, `Sources/AppCoordinator.swift`, `Sources/Agent/prompts.md`
- `Tests/Present/KeyComboParserTests.swift`, `Tests/Present/QuickActionHandlersTests.swift`, `Tests/Agent/AgentInstructionTests.swift`, `scripts/test-integration.sh`
