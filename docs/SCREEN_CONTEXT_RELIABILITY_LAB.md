# Screen Context Reliability Lab

This evaluates whether the **actual compact Companion context** (`app`,
`focusedField` or `selection`, and a local screenshot path) is sufficient for
the **existing** CUA JavaScript interface to re-identify and edit the original
field. It does not introduce a second editing tool.

## What constitutes a result

Every attempt has four independently recorded stages:

1. **Capture:** correct app, exact original window, focused element, selected
   text/caret; no protected text or fabricated values. The Swift reader is
   covered by `WindowContextTests.swift` and `SCREEN_CONTEXT_CONTRACT.md`.
2. **Resolution:** CUA rebinds `{pid,windowId}`, obtains a **fresh** `app.query`
   snapshot, and requires one actionable match. Historical AX indices must
   not be reused. The foreground app may differ from the captured window.
3. **Editing:** a single agent JS invocation may make multiple native calls.
   The deterministic script refuses truncated text, changed text, multiple
   matches, repeated selection strings, and invalid UTF-16 caret boundaries.
4. **Independent oracle:** the fixture, not the agent response, records the
   original object's private identity, exact expected post-edit value, all
   sibling values, formatting, and whether input occurred at all. A CUA
   acknowledgement is **not** a sufficient success criterion.

Outcome categories are `pass`, `unresolved` (safe but unsupported),
`wrong_target`, `formatting_loss`, `unknown_after_dispatch`, and
`unexpected_effect`. Missing IDs or ancestry that CUA cannot currently query
lead to safe refusals or explicit safety failures, never silently accepted
first matches.

## Offline simulation (safe while the Mac is being used)

From `ComputerUse/`:

```sh
npm run build
node --test --test-timeout=8000 tests/screen-context-lab.test.mjs
node scripts/run-screen-context-lab.mjs --seeds 8 --fuzz 250 --report /tmp/screen-context-lab.json
```

Or `npm run lab:screen-context` for the default larger matrix. The report
contains only synthetic scenario names, counts, native operation names, and
oracle verdicts. It does **not** include raw text values, screenshots, local
image paths, credentials, or user app content.

Each scenario executes through the real `Runtime` and `UpstreamNativeProvider`
with a simulated native-driver transport. The simulated Driver implements its
snapshot/index-token and app/window-binding rules; **no actual desktop I/O**
occurs. Scenarios cover duplicate identifiers, ambiguous named fields,
multiple windows, unrelated foreground changes, stale text, Unicode caret,
missing selection range, read-only source, protected input, element replacement,
rich-text flattening, native refusal, and unknown delivery. The fuzz runner
adds deterministically seeded fields, labels, duplicates, and reorderings.

**Exit codes:** `0` = no observed release-gate violations, `1` = unexpected
regression, `2` = invalid CLI arguments, `3` = at least one **known or new
safety-critical failure**. A green `node --test` means the detector correctly
identified both successes and seeded failures; it does **not** make an unsafe
matrix run green. A full release gate must pass with exit `0`.

### Exact locator extension and remaining gaps

- **Corrected in source:** `app.query` now carries `focusedField.id` and
  `within` to the pinned-window Driver `find`. Exact AX identifiers and
  ordered ancestor-label suffixes filter matches **before** issuing action
  tokens. Companion requires `selector_verified` plus matching metadata;
  older drivers that ignore the new fields fail closed. Duplicate labels
  and the disappearing-target/different-ID decoy are regression cases.
- **Element recreation:** replacing an editor with an indistinguishable new AX
  object can still defeat the compact signature **even with the same AX ID
  and ancestor names**. A structural fingerprint is not a durable element
  identity or proof of continuity.
- **Rich text:** a successful full `AXValue` write can flatten formatting.
  A plain-text-only contract must not be assumed safe for rich editors.
- **Unknown delivery:** failure after native dispatch can leave the intended
  text changed. Never replay the write without an independent observation.

These are **failures of sufficiency**, not harness crashes or harmless model
hallucinations. Do not claim a universal one-call edit capability until the
unsafe cases are addressed and retested with the signed native Driver.

### Verified offline baseline — 2026-11-08

In a completed **synthetic** run of 29 named scenarios × 8 variants plus
500 seeded adversarial cases (732 total):

| Independent oracle outcome | Count |
|---|---:|
| Exact verified edit | 218 |
| Safe refusal, no write | 426 |
| Wrong-target write detected | 72 |
| Formatting destruction detected | 8 |
| Unknown effect after native dispatch | 8 |
| Unexpected harness regression | 0 |

The deterministic agent JS cell was invoked once per scenario. Simulated
median/p95 durations were 32.9/35.5 ms; **these are not timings of the real
signed Driver or an LLM**. The report's release gate exited **3 (red)**.
The precise metadata-only JSON report is retained locally in
`$HOME/.local-system/scratch/2026-11-08/screen-context-final-report.json`.

Validation separately passed 322 Node tests, 25 Python tests, 37 focused
Swift tests, and 6 native fixture serialization checks. The AppKit fixture
compiled with Swift 6. **No signed live-driver acceptance or real-app editing
test was run**, so no real-application compatibility claim is implied.

### After exact AX identifier/ancestor selector integration — 2026-11-08

The native fork source is committed and published as
`15f6e4a68cf2e18359d2070d40ee6acd32e39536` on
`companion/screen-context-verified-selector`, and Companion pins that SHA.
The existing `app.query` now supports exact `id` and ordered named ancestor
`within` matching. Companion checks the Driver's `selector_verified` evidence
and returned identifiers/ancestors; older installed Drivers that cannot
attest these constraints fail closed.

In a new **synthetic** run of 31 named scenarios × 8 variants and 500 seeded
adversarial cases (748 total):

| Independent oracle outcome | Count |
|---|---:|
| Exact verified edit | 400 |
| Safe refusal, no write | 289 |
| Wrong-target write detected | 43 |
| Formatting destruction detected | 8 |
| Unknown effect after native dispatch | 8 |
| Unexpected harness regression | 0 |

All 16 named disappearing-target/moved-window decoy cases now safely refuse,
as do all 37 seeded disappearing-target cases, compared with 29 wrong-target
writes in these corresponding cases before the selector change. The remaining
43 wrong-target outcomes all involve replacement objects reusing identical
AX identifier, name, ancestry and text. The **release gate remains red**
(exit 3), and formatting and unknown-delivery risks remain unchanged.

**Why adding more selectors cannot fix the remaining identity failure:** the
`unique` and `reused-element-identity` fixtures expose exactly the same model
context and native-query-visible fields while referring to different original
objects. A selector-only algorithm receives identical inputs in both worlds,
so cannot authorize the first and refuse the second. A dedicated regression
test now enforces this indistinguishability. Releasing requires a private AX
object identity anchor captured at invocation and verified at native mutation
dispatch (or an explicit conservative refusal), not an altered oracle or an
assumption that matching AX identifiers imply object continuity.

Measured synthetic median/p95 durations were 33.3/38.0 ms; these are not
signed-Driver or model latencies. The exact report is stored at
`$HOME/.local-system/scratch/2026-11-08/screen-context-id-ancestor-report.json`.
Native Rust core tests (1,105 passed, one ignored), focused macOS native test,
macOS crate check, native executable build, and Companion checks (324 Node,
25 Python) passed. The actual installed signed `CuaDriverLocal.app` was not
replaced or run; **real-app editing remains unverified**.

## Native macOS test fixture, opt-in only

`ComputerUse/tests/NativeFixture.swift` includes a `ContextSignatureLab` AppKit
window with three identical `AXTextField` labels, different AX identifiers and
labeled parents. Its `state.json` records **private NSView object identities**
and every field's value, independently of CUA. It supports mailbox commands:

| Action | Effect |
|---|---|
| `showContextSignatureBackground` | Orders the fixture window behind other windows; does not activate the app |
| `resetContextSignature` | Recreates all three disposable fields |
| `mutateContextSignature` | Variants `reorder_groups`, `change_b_value`, `replace_b_same_identifier`, `replace_b_new_identifier` |
| `focusContextSignatureB` | **Explicit foreground action**; never used by automated background acceptance |

The fixture is built/installed through the existing pinned signed-fixture
process (`ComputerUse/scripts/build-fixture.py`). Never replace a running
fixture or the installed `CuaDriverLocal.app` without the repository's
signing/provenance gates.

When the disposable signed fixture is already running and an exclusive CUA
controller lease can be obtained, the gated read-only acceptance script is:

```sh
COMPANION_SCREEN_CONTEXT_LIVE=1 \
COMPANION_UPSTREAM_ACCEPTANCE_CONFIG=/absolute/path/to/fixture-config.json \
node ComputerUse/scripts/screen-context-live-acceptance.mjs --run
```

It refuses an active foreground fixture, uses fixture-only application scope,
forbids coordinate input, queries duplicate fields in one agent tool call,
confirms that `id` and `within` each resolve the correct field among three
identically labelled controls, checks every native field was unchanged, and verifies
the fixture remained in the background. It never types into user-owned apps.
It is not part of the default automated suite and must not be counted as
executed unless a real signed fixture run actually completed.

## Real application compatibility protocol

The synthetic harness proves wiring, ambiguity handling, and independent
verification. It does **not** prove that each app exposes its AX identifiers,
supports setting its value, or accepts background input.

Use disposable documents/accounts and record exact OS/app version, content
type, AX role/name/id/ancestor availability, window/PID identity, query match
count, requested operation, actual text and styling, foreground effects,
native delivery certainty, elapsed time, and oracle result. Initial matrix:

| Family | Sample targets | Critical oracle |
|---|---|---|
| Native plain text | TextEdit, native AppKit fixture | Exact range/value; sibling unchanged; background window retained |
| Native rich text | Notes, Mail, Pages | Formatting and attachments survive; no full-field flattening |
| Web | Chrome text inputs, Gmail compose | Contenteditable AX coverage; correct compose among duplicates |
| Electron | VS Code, Slack | Editor lifecycle, focus and multiple matching fields |
| Read-only | Safari page, Preview PDF | Source selection captured; **no invented editable destination** |
| Terminal | Terminal.app | No accidental Return/command execution |

Pass an app/configuration only after a separately verified signed-device run.
Unknown app states and permission failures must be reported as unsupported;
never fill the coverage matrix with assumed results.

## Release gates

Require **zero** wrong-target writes, protected content leaks, formatting
destruction, and unclassified uncertain deliveries. Report safe refusals,
unique-resolution rate, exact verified-edit rate, one-agent-call rate, and
median/p95 latency separately. For the supported deterministic fixture cohort,
target at least 99% unique resolution and exact verified edits. Gate also on
unmodified siblings and unchanged active user app. A passing test runner
cannot override a red safety report.

Real-app and actual-agent trials should follow this ordering: synthetic
Swift/Node tests → signed background fixture observation → disposable
background write → disposable real-app writes → model-in-the-loop one-call
evaluation. Do not auto-fix/retry ambiguous edits or broaden permissions in
order to improve a score.
