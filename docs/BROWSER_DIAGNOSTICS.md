# Browser diagnostic correlation

Implemented source behavior, 26 October 2026. This instrumentation does not change tab access, connection lifetime, website permission UI, browser settings or installed releases.

## Identity and authority

The trusted host sends MCP `tools/call` `params._meta["dev.macvoicecompanion/diagnostics"]` with `v: 1`, UUID `runID` and `toolCallID`, and optional UUID `interactionID` and `submissionID`. MCP SDK 1.32.1 exposes the original metadata as handler `extra._meta`; an in-memory SDK transport test verifies this path. No model-authored JavaScript or arguments supply the envelope.

The server consumes metadata only after validating an existing host lease. Malformed metadata is ignored without changing execution admission. Standalone clients and denied host requests cannot assert trusted IDs. Diagnostic IDs never authorize native or browser actions. The backend writes the host run as `hostRunID` to distinguish it from the process journal's `runId`.

The journal retains tool, execution and operation IDs plus `spanId`/`parentSpanId`. Trusted tool starts and ends carry the same IDs. An unauthorized request has uncorrelated start/end evidence. Host Stop/revocation, pending operations, late receipts and retirement retain the execution's original IDs; they are not relabeled as a subsequent tool call.

## What timings establish

| Marker | Observable boundary |
| --- | --- |
| `tool_start` / `tool_end` | Authorized handler admission through handler completion; does not prove serialized bytes reached the host |
| `admission` | Desktop lease acquisition and configured native-readiness checks |
| `evaluator_startup` | JavaScript evaluator creation/readiness, or reuse |
| `extension_worker_startup` | Sidecar creation/readiness, or reuse; does not mean Chrome connected |
| `browser_preflight` | Configured Chrome process presence check |
| `browser_credentials` | Private token-file load, without token/path logging |
| `browser_factory` | Pinned Playwright extension factory, including its extension/CDP connection work |
| `cdp_readiness` | Factory returned an attached, connected browser with one existing context |
| `browser_readiness` | Browser-provider connection/context establishment or ready-state reuse |
| `target_resolution` / `document_validation` | Exact registered tab and document checks |
| `browser_permission` | Existing borrowed/owned tab input checks; this is not a site-permission service |
| `snapshot`, `locator_resolution`, `locator_action`, `navigation`, `pointer_preparation` | Existing engine operation boundaries |
| `browser_dispatch` | Browser API invocation attempted; independent delivery/application effect remains unverified |
| `browser_cleanup` / `cleanup` | Sidecar/provider retirement and confirmation/failure |

`cold` means the corresponding worker or browser connection has not been established. Worker `reused` can coexist with browser `cold`, including a cached connection failure. Browser `warm` means an existing browser connection is present. No connection is kept alive for extra turns by this instrumentation.

The parent journal owns sequence and receive timestamp. Worker events also carry `sourceInstanceID`, `sourceSequence`, `sourceTimestamp` and `processRole`; `elapsedMs` is measured with a monotonic clock in the emitting process. Do not subtract timestamps or monotonic clocks across processes. Span nesting and IDs establish causal relationships; wall-clock ordering across processes is descriptive only.

The factory currently combines extension/native-messaging/CDP handshake stages. It does not expose independent internal handshake spans. JSON serialization, transport flushing, target-side effects and UI publication require their own observations. A successful browser RPC is not an application-effect oracle.

## Inspection

The existing private, bounded journal remains the only backend store: two files per run, default 256 KiB per file, a 256-entry pending queue, and four closed runs retained by default. Active/unknown owners are conservatively preserved. Failed live runs are not automatically archived forever; preserve a failed fixture bundle before retention prunes it.

```sh
python3 scripts/diagnostics.py --directory /absolute/private/diagnostics inspect --interaction UUID
python3 scripts/diagnostics.py --directory /absolute/private/diagnostics inspect --host-run UUID --tool-call UUID
python3 scripts/diagnostics.py --directory /absolute/private/diagnostics inspect --run UUID --operation UUID --limit 100
```

Cross-run selectors scan at most 256 runs. Results report shown/omitted records/runs and `selectionIncomplete`. Each run reports corrupt/read/truncation errors, sequence gaps or rotation, missing close health, capture loss and unfinished spans. An open or historical capture with no close-health snapshot is explicitly incomplete. `summary` counts correlated failure incidents, suppressing propagated execution/tool failures while retaining separate lifecycle/admission failures.

Writers, IPC forwarding and the reader allowlist omit JavaScript, URLs, titles, page/DOM text, locators, typed values, credentials, token-file paths and raw errors. Target/document aliases are locally generated UUIDs. Worker diagnostics cannot overwrite host correlation, runtime execution IDs or emit forged lifecycle revocations through the forwarding path.

Metadata can locate a slow or failed boundary; it cannot replay an arbitrary authenticated webpage or reconstruct its network responses and user edits. Frozen fixture scripts and independent target-side oracles remain required for reproducible acceptance.

## Verification

`tests/browser-diagnostics.test.mjs` covers actual MCP metadata propagation, denied/standalone/malformed metadata, pre-evaluator admission failure, real child-process startup with nonrunning-browser preflight, repeated failed connection behavior, borrowed-tab refusal and stale documents versus a fake target's input counter, Stop and late browser results, sidecar IPC filtering and an actual child crash, inspector selectors/rotation/loss, and tracing-sink failure isolation.

The complete candidate suites passed 272 Node tests and 110 Python tests. These are deterministic source/runtime checks, not installed-build or live authenticated-browser acceptance. No Chrome preferences, TCC, credentials, helper installation or running-user-app state changed.
