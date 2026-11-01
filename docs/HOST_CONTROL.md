# Host-controlled execution — protocol 1

Companion and desktop Codex use the separate installed MCP runtime. Historical native Stop acceptance and current lifecycle repair evidence cover different builds and boundaries. See [lifecycle repair](LIFECYCLE_REPAIR.md) for the current tested candidate, errors and deployment blocker.

## Ownership

Compatible idle connections share the helper; the first JavaScript cell acquires controller ownership across calls. Host retirement releases it only after native/browser cleanup. Standalone release tools are excluded in host mode. See [multi-client control](MULTI_CLIENT_CONTROL.md).

The trusted launcher owns an inherited duplex control stream. The MCP process owns `HostAuthority`, its expiring turn lease and retirement state. `Runtime` owns evaluator execution and pending dispatches. Native and browser providers own their exact resource cleanup.

Set `COMPANION_CUA_HOST_FD` to the dedicated inherited descriptor, at least 3. It must be an existing socket or pipe. Invalid configuration fails startup; it never falls back to unmanaged execution. The descriptor is not inherited by evaluator or Chrome connection children. No host-control listener, token file or host credential is exposed through MCP.

For a Node launcher, create the fourth stdio pipe explicitly:

```js
const child = spawn(node, [serverPath], {
  env: { ...reviewedEnvironment, COMPANION_CUA_HOST_FD: '3' },
  stdio: ['pipe', 'pipe', 'pipe', 'pipe'],
});
// Agent MCP uses stdin/stdout; only the trusted host uses child.stdio[3].
```

Without this opt-in the existing standalone MCP contract remains available. The generic configuration renderer does not create a host pipe and is not a Companion host integration.

Authentication here means possession of that inherited host transport and an issued turn capability. This remains trusted local software, not isolation from hostile processes running as the same user or an OS sandbox for evaluated code.

## Control messages

The stream carries newline-delimited JSON. A trusted bootstrap failure emits `startup_failed` with the shared typed error before MCP startup. A ready runtime first emits `{"event":"ready","protocol":1}`. The host uses increasing positive integer request IDs. Responses contain the same `id` and either `result` or a fixed `error`.

| Request                                                           | Result / behavior                                                                                                                             |
| ----------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| `{"id":1,"method":"begin","turnId":"accepted-run","ttlMs":30000}` | Issues a random `lease`, `epoch` and lifetime while idle. Each turn ID is single-use in this process.                                         |
| `{"id":2,"method":"end","lease":"…","reason":"stop"}`             | Fences admission and starts retirement synchronously; responds after cleanup is confirmed or its deadline fails. `turn_end` is also accepted. |
| `{"id":3,"method":"status"}`                                      | Reports phase, epoch, cleanup and the active lease's remaining lifetime. Never returns the capability.                                        |

The MCP caller supplies the issued `lease` with `js`, `js_reset` and `js_add_node_module_dir`. The host-control transport itself never enters evaluated JavaScript. Host mode excludes the unauthenticated compatibility `turn_ended` tool. A model cannot grant or extend a turn through MCP.

The Companion bridge injects the capability for a captured accepted run, keeping it out of model-authored JavaScript. Merely looking up whichever run is active when a delayed tool request executes would give stale work fresh authority.

Cached identical control requests return the same receipt without repeating the operation. Conflicting reuse closes the channel. The latest 256 receipts are retained; older request IDs are refused without replay. A cached begin receipt does not renew or reactivate its capability. At most 4096 distinct turns are accepted per process; restart through the host after that bound.

Frames are limited to 8 KiB, buffered batches to 64 KiB and pending replies to 16. Malformed, oversized or conflicting control traffic fences the connection, retires resources and causes a nonzero process exit. Normal host EOF also retires authority. MCP EOF closes the owned host descriptor after cleanup, so it cannot keep the process alive.

## Retirement and recovery

```text
idle → active → retiring → idle
                    ↘ failed → explicit host end retry → retiring
host disconnect → retiring → closed
```

Expiry and host Stop immediately invalidate the capability. Runtime admission is rechecked after evaluator startup and at output/RPC boundaries; native SDK steps also revalidate before subsequent driver calls. Stop aborts the active signal before returning to the host request handler. Cross-process operations already admitted may still have effects.

A confirmed acknowledgement requires provider retirement and settlement of all tracked dispatched replies. Native session/runtime cleanup now also retires its detached window observer lease and pending late report; stopped work cannot republish them. Ownership is captured from canonical dispatch ancestry. See [observer lifecycle](WINDOW_OBSERVER_LIFECYCLE.md). It does not prove that an application undid input, cancelled network side effects or finished its animations. Browser detach preserves physical tabs; native cleanup uses the exact owned session. Input is never replayed automatically.

The default cleanup deadline is 15 seconds. Failed or timed-out cleanup stays fenced even if work later finishes; an explicit host `end` retry can confirm recovery. Unconfirmed retirement receipts include the shared typed error. A fresh turn is unavailable until confirmation. Host disconnect is terminal for this process. A turn ending also clears evaluator bindings and registered module roots; ordinary `js_reset` retains its prior module-root behavior.

Ordinary diagnostics retain fixed `host_stop`, `host_turn_end`, `host_expired` and `host_disconnect` reasons, not capabilities or arbitrary host turn labels.

## Companion integration

`mac-voice-companion/Sources/ComputerControl/ComputerUseBridge.swift` owns the accepted-run binding and injected capability. `ComputerUseTransport.swift` owns the MCP child, two protocol lanes, explicit inherited descriptor and child reaping. `CodexClient` checks the captured run/thread/confirmed turn before tool invocation. The coordinator retains one bridge across worker replacement so unresolved cleanup cannot be discarded. Stop/Force Stop, terminal, cancellation and shutdown are wired in source. Foreground/visual policy is injected per accepted run; native coordinate denial is enforced before dispatch. Text/images, error status and structured delivery/effect metadata are preserved.

Current Companion automated integration passes 265 tests; backend Node/Python and signed helper/MCP results are recorded in [lifecycle repair](LIFECYCLE_REPAIR.md). Actual signed Companion Stop/Force Stop acceptance on the repaired pair remains pending safe deployment. The app's `docs/COMPUTER_USE_MCP.md` owns its integration contract.

The real-pipe subprocess tests and disposable Chrome host-gate trial validate different boundaries. The Chrome trial calls the trusted authority owner directly; its transport is in-memory MCP. Neither substitutes for the final signed end-to-end deployment.

Signed native fixture acceptance runs with `python3 scripts/native-regression.py --run --host-controlled`. The launcher owns a real host pipe plus MCP stdio. Its eleven scenarios cover value writes, paste, typing, selection, key, hotkey, click, secondary AX action, drag, coordinate scroll and indexed scroll. Each requires a native pending Stop receipt, exact inactive-session cleanup before host acknowledgement, stale capability refusal and successful fresh-session input. Interrupted typing/gestures additionally check target-side partial delivery and release; scroll animation settling is separate from input retirement. The native adapter includes fixture-only stalls and typing pacing to make admission observable.

The runner preserves failed trials and uses separate host-mode reports. Non-gesture scenarios also compare fixture-owned window state with exact native desktop bounds before initial and recovery input; a Stage Manager thumbnail cannot pass that precondition. See `research/native-host-acceptance.json`. These are single-host fixture results, not repeated paired reference acceptance or a guarantee across arbitrary applications.
