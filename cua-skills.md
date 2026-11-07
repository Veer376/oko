# CUA agent semantics — observed gaps and proposed aliases

Status: **review notes, not implemented API changes**. Evidence: three live Companion tasks on 2026-11-07 (Heyclicky, WhatsApp, Finder). Keep the existing CUA/native driver contract and safety/authorization checks underneath any ergonomic JavaScript facade.

## Observed mistakes vs actual contract

| Agent's natural attempt | Current contract | Observed failure | Possible skill or facade improvement |
| --- | --- | --- | --- |
| `const app = cua.getApp("Google Chrome"); await app.click(119)` | `const app = await cua.getApp("Google Chrome"); await app.click(119)` | `app.click is not a function` because **app was a Promise**, not because `click` is absent | Show a complete awaited binding example as the first skill snippet; optionally offer a friendlier high-level helper, without disguising async work |
| `await app.click({index: 22})` | `await app.click(22)`; coordinates are `[x,y]` | `Target must be index or [x,y]`; repeated 3 times on WhatsApp | Consider accepting `{index: 22}` as an alias while preserving numeric index semantics, fresh observation requirement and refusal behavior |
| `apps.filter(a => a.name.toLowerCase()...)` | `cua.listApps()` returns `{id, displayName, isRunning, pid}`, not `name` | `Cannot read properties of undefined (reading 'toLowerCase')` | Alias `name` to `displayName`; consider explicit `bundleId` alias for `id`. Document stable fields; add tests |
| `await cua.getApp("WhatsApp")` | A string can match exact bundle ID, exact display name or launch path **when unambiguous**; otherwise use `cua.listWindows()` + `cua.getApp({pid,windowId})` | WhatsApp selector was missing/ambiguous; no action was dispatched | Offer human-friendly unique-name resolution with useful candidate metadata; do **not** silently select an arbitrary same-name process/window |
| Repeated `cua.getApp({pid,windowId})` just to act | Binding is persistent in an authorized run; `getApp` automatically emits a full AX snapshot | Repeated long AX output / extra agent context; WhatsApp had 22 CUA calls and ~237K tool-result characters | Teach reuse of an already bound app; consider bounded/diff/concise observations or `emit:false` on binding, with explicit fresh observations before acting |

## Simple app names and bundle IDs

- `com.apple.Clock` is a bundle ID, whereas `Clock` is a display name. **The API does not inherently require bundle IDs**: `getApp("Clock")` may already work when exact and unambiguous (source: `ComputerUse/src/native/provider.ts`, `resolve`).
- `listApps()` currently exposes `id` (typically bundle ID) and `displayName`. The agent should not have to guess which property represents a human name. Prefer `name` / `displayName` aliases and `bundleId` / `id` aliases in the facade.
- Handle name collisions and multiple windows explicitly. Safe resolution must remain restricted to authorized applications/windows; use `{pid,windowId}` only when needed. Never automatically choose the first matching process.

## Proposed skill examples

```js
// Current supported API, without aliases
const apps = await cua.listApps({emit:false});
nodeRepl.write(apps.map(({displayName, id, pid}) => ({displayName, id, pid})));

const app = await cua.getApp("Google Chrome"); // Promise must be awaited
await app.getAXState();                        // observe current element indices
await app.click(22);                           // number, NOT {index: 22}
await app.getAXState();                        // verify the effect
```

Document the precise `getApp` matching rules, app inventory fields, supported `click` target variants and error-recovery patterns in the bundled skill and runtime-generated documentation. Prefer small canonical examples to an unstructured method list.

## Decisions / tests to run before implementing aliases

1. **Skill-first baseline:** replay deterministic Heyclicky and WhatsApp-like fixtures with corrected examples; measure invalid calls, model time, tool-result size and success.
2. **Facade aliases:** test `name`, `bundleId`, and `click({index})` without changing the low-level/native API. Preserve explicit refusals for unknown keys or ambiguous app selection.
3. **Action and recovery quality:** after repeated validation errors, return the expected signature and discourage reflection/probing loops; avoid auto-retrying uncertain effects.
4. **Output ergonomics:** verify concise rebind output reduces tokens without hiding important window/AX changes; do not assume a successful tool call proves the intended UI action.

## Classification of these three incidents

- **Heyclicky:** agent skipped `await` on `getApp`, so both attempted clicks failed on a Promise; its second attempt also used unsupported `{index}` syntax, but never reached facade validation. Navigation later verified. No native-driver breakdown observed.
- **WhatsApp:** `name` versus `displayName`, ambiguous window targeting, three invalid object-form clicks, repeated observations; later external model HTTP 429. The message's actual delivery was not independently verified.
- **Finder:** proxy/model HTTP 429 occurred before CUA dispatch. Separately, voice transcription confused `.env` and `.enp`; this is not an observed CUA wrapper bug.

**Engineering boundary:** Distinguish verified facade/API ergonomics gaps from unproven IPC/native-driver defects. Proposed aliases are a design option, **not yet added to the installed Companion runtime**.
