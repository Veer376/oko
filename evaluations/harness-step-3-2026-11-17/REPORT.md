# Harness step 3: command runner and sandbox

2026-11-17 · `codex/custom-harness` · macOS 27.0.1 (26A434), arm64 · Xcode 27.2 (27B52).

## 1. What was built

The runner and Seatbelt boundary are implemented without app call sites. `OkoAgentRuntime` is unchanged; the custom harness still advertises an empty tool list. Step 4 has not started. Nothing is committed or pushed by this step.

| Files | Ownership |
| --- | --- |
| `Sources/Agent/Harness/CommandSandboxPolicy.swift` | Plain folder/network policy, default scratch policy, shared protected paths and command environment names. |
| `Sources/Agent/Harness/SeatbeltProfile.swift` | Canonicalization, parameterized profile construction, explicit denies, protected ancestor pinning and resource loading. No unsandboxed alternative. |
| `Sources/Agent/Harness/CommandRunner.swift` | Request/result types, single-command admission, Swift task cancellation and permanent asynchronous shutdown. |
| `Sources/Agent/Harness/CommandProcess.swift` | Sole owner of the child PID, group, pipes, timeout, bounded drain, signals and reap; runs on a dedicated GCD queue. |
| `Sources/Agent/Harness/CommandOutput.swift` | Bounded byte head/tail capture, exact captured/dropped counts and lossy UTF-8 presentation. |
| `Sources/Agent/CodexRuntime.swift`, `Sources/Permissions/ResourcePermissions.swift` | Consume the shared protection list; the native Codex profile and permission-store behavior are preserved. |
| `Resources/HarnessSandbox/` | Three pinned Codex `.sbpl` files, unchanged after their two-line provenance headers. |
| `Resources/HarnessSandboxLicenses/` | Upstream Apache-2.0 license and NOTICE, with adaptation provenance. |
| `Tests/Agent/Harness/Execution/CommandRunnerTests.swift`, `Tests/Agent/Harness/Execution/CommandSandboxTests.swift`, `Tests/Support/CommandTestFixture.swift`, `Tests/CommandProbe/main.c` | 30 tests, cached real-sandbox availability probe, isolated temporary fixtures and a test-only process executable. |
| `.gitignore`, `project.yml`, `Oko.xcodeproj/project.pbxproj` | Track/package the policies and notices; build the probe only as a test dependency. |
| `scripts/test-integration.sh`, `docs/HARNESS_PLAN.md`, this report | Include the new suites in automated integration and record step status/evidence. |

The unrelated voice prompt, Parakeet evaluation, Claude worktrees and Fable brief were preserved. The existing Fable edits in the plan were retained. No credentials were read, no sign-in was refreshed, and no installed app, signing identity, entitlement or TCC permission was changed.

## 2. Design decisions and departures

### Reference evidence

The primary source was cloned outside the repository at tag **`rust-v0.157.0`**, commit **`00c972ed5d6ff6499317fd41b7f23605b8e6850d`**. Reviewed the brief's Seatbelt implementation/policies/tests, execution/spawn code, process-group helpers, output truncation/result types and denial detection; also followed the minimal-profile and implicit scratch implementations. No denial detector was implemented.

The [`include_platform_defaults` implementation](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/protocol/src/permissions.rs) confirms that restricted `:minimal` reads select the platform-default resource. The [process profile builder](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/sandboxing/src/seatbelt.rs) additionally reads `/Applications`; this is retained so developer tools installed with Xcode start. Preferences IPC is enabled upstream only for unrestricted filesystem reads and is omitted here.

The secondary comparison used `anthropics/sandbox-runtime` commit **`0bbebed0aa9a8e628dc4df8bc30293550a1988eb`**, including [`macos-sandbox-utils.ts`](https://github.com/anthropics/sandbox-runtime/blob/0bbebed0aa9a8e628dc4df8bc30293550a1988eb/src/sandbox/macos-sandbox-utils.ts) and the macOS sandbox/Apple Event tests. It starts from broader filesystem reads, permits preference reads and more shared memory/Mach/IOKit access, and offers opt-in Apple Events. Those additions are not adopted: the target is Oko's restricted Codex boundary. Both implementations protect denied paths against ancestor renames; the tests here exercise that behavior on this Mac.

### Policy

- The seven protected roots have one production definition, used by the Codex profile, harness default and permission store. A native-profile snapshot and the unchanged existing permission tests verify the refactor. The permission store retains its additional preferences-plist protection.
- Default directory writes cover scratch only; `TMPDIR` comes from `CodexRuntimeSettings.environment` and is `scratch/Temporary`. The caller prepares existing directories; the runner does not create them. Skills reads are deliberately absent.
- **Narrower than Codex:** its [implicit process scratch grants](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/sandboxing/src/seatbelt_scratch.rs) include `/private/tmp` and `/private/var/tmp`. These broad grants are omitted to satisfy the brief's scratch-only write requirement. Ordinary shell, git and Python startup succeeded without them. Platform special-device writes remain as listed below.
- Grants require existing directories and `realpath` resolution. Nested writable symlink components are rejected as in Codex; root-level macOS aliases are accepted. Absent deny paths resolve their nearest existing ancestor and preserve the missing suffix; dangling/cyclic symlinks fail closed. Both logical and resolved denied paths are protected.
- All caller paths are `-D` arguments. Read/write denies cover literal roots and descendants and occur after allowances. Writable roots and writable ancestors of protected/read-only paths cannot be unlinked/renamed. Directory-root inode pinning plus real tests cover rebinding by an external rename.
- Exact read+write grants resolve to write. A broad read grant preserves a narrower write grant. A read root inside a broader writable root is a read-only carveout. `.git`, `.agents`, `.codex` and `.aws` under writable roots are read-only. Explicit deny always wins, including over an exact grant. More complex nested re-grant precedence is not an API promise.
- The upstream PTY allowances remain in the unmodified base/platform resources, but the runner creates no PTY or interactive session. Network proxies, socket allow-lists, glob policies, daemon transport rules, symlinked-Codex-home exceptions and other operating systems are omitted as scoped by the brief. Apple Events are explicitly denied in addition to deny-default.

### Process and output

- Only absolute `/usr/bin/sandbox-exec` is spawned. Arguments remain an array; there is no shell parser. Executable resolution uses the supplied allowlisted `PATH`/cwd. A missing/non-executable program is a typed start failure; an explicit shell exit 127 remains a normal command exit.
- `posix_spawn` sets a new process group and `POSIX_SPAWN_CLOEXEC_DEFAULT`, resets signal dispositions/masks, maps stdin to `/dev/null`, and exposes only stdout/stderr pipes. Extra environment names are removed at the boundary. Values come from the request; step 4 will supply `CommandSandboxPolicy.environment(settings:)`.
- One active run per instance; a concurrent run is explicitly refused. `shutdown()` closes admission, cancels the active run and waits for cleanup. Stop returns a result and preserves output rather than throwing cancellation.
- **Timing differs from Codex:** both timeout and Stop send TERM then KILL after **250 ms**, per the brief. Codex's pinned execution path kills immediately on timeout and uses a shorter cancellation grace. Output drain after direct-child exit is **250 ms**, compared with Codex's two-second drain bound. There are no timeout/cap defaults here; callers provide them. Poll cadence is **10 ms**; each stream gets at most **16 KiB** per drain pass to prevent a flood from starving cancellation.
- `waitid(..., WNOWAIT)` observes exit without releasing the leader PID. The last group signal is sent before `waitpid` reaps the leader. The [Codex macOS group-signal fallback](https://github.com/openai/codex/blob/rust-v0.157.0/codex-rs/utils/pty/src/process_group.rs) is adapted: on EPERM, enumerate members, recheck their group and signal the leader last. No blocking POSIX I/O occurs on the main actor or Swift cooperative pool.
- Each of stdout, stderr and combined output keeps at most the requested byte cap, with a fixed head and circular tail. The combined stream is observed pipe-read order, not guaranteed cross-stream write order. Persistent output storage is bounded by three caps plus the read chunk; constructing a result/string uses bounded additional copies. A **16 MiB per-capture allocation ceiling** rejects unreasonable requests; it is not the step-4 tool default. The flood tests verify byte counts and head/tail contents, not process RSS.
- **Output differs from Codex:** byte budgets and lossy UTF-8 decoding avoid another dependency; Codex also supports legacy encodings and different presentation/truncation policies. Original retained bytes remain available. Step 4 owns model-facing result formatting and exit-code conventions.
- **One result-type extension to the brief:** `statusUnavailable`, with a typed wait issue, covers the exceptional case where the OS cannot supply a child status. Inventing a normal exit, signal or user Stop would be misleading. Start failures and output/signal/wait issues carry categories/errno, not environment values or credential-bearing messages. Runtime `sandbox-exec` profile/exec errors can still appear as its nonzero exit with stderr; they are not misclassified as successful boundary tests.
- The test probe is a separate C executable so environment and FD tests inspect the actual inherited state without Swift/runtime initialization noise. Coverage instrumentation was disabled **only for that probe**: its startup previously added `__LLVM_PROFILE_RT_INIT_ONCE`, causing the one initial test failure. The strict environment assertion was retained and now passes. No app signing settings changed.

## 3. What the profile allows beyond files and network

This is an inventory of the effective policy text, not a claim that every service can be exercised successfully. All unlisted operations start denied. Resources are copied from the pinned source; a byte comparison confirmed that only their provenance headers differ.

### Mach services

Always allowed global `mach-lookup` names (21):

```text
com.apple.PowerManagement.control
com.apple.analyticsd
com.apple.analyticsd.messagetracer
com.apple.appsleep
com.apple.audio.AudioComponentRegistrar
com.apple.audio.audiohald
com.apple.bsd.dirhelper
com.apple.diagnosticd
com.apple.dt.automationmode.reader
com.apple.espd
com.apple.logd
com.apple.logd.events
com.apple.secinitd
com.apple.system.DirectoryService.libinfo_v1
com.apple.system.logger
com.apple.system.notification_center
com.apple.system.opendirectoryd.libinfo
com.apple.system.opendirectoryd.membership
com.apple.trustd
com.apple.trustd.agent
com.apple.xpc.activity.unmanaged
```

Network-enabled additions (five; the network resource also repeats three already-allowed names):

```text
com.apple.SecurityServer
com.apple.SystemConfiguration.DNSConfiguration
com.apple.SystemConfiguration.configd
com.apple.networkd
com.apple.ocspd
```

There are no caller-supplied Mach names. A final `(deny mach-lookup (xpc-service-name-prefix ""))` preserves Codex's XPC-service restriction; it does not mean the explicitly allowed global Mach names above disappear.

### Apple Events, preferences and operation classes

| Class | Allowance/restriction |
| --- | --- |
| Apple Events / Launch Services | `appleevent-send` explicitly denied. No `lsopen`, Apple Events service, WindowServer or Accessibility service grant. |
| Preferences | No `user-preference-read` or write grant, no cfprefsd agent/daemon lookup or `apple.cfprefs.*` shared-memory grant. `/Library/Preferences` remains filesystem-readable in Codex's minimal platform set; this is distinct from user-preference IPC. |
| Processes | `process-exec`, `process-fork`; `process-info*` and `signal` limited to `target same-sandbox`. No privileged task-port grant. |
| IOKit | `iokit-open` for registry entry class `RootDomainUserClient` only. No IOSurface, screen-capture or accessibility client addition. |
| POSIX IPC | `ipc-posix-sem`; shared-memory read-data/write-create/write-unlink for names matching `^/__KMP_REGISTERED_LIB_[0-9]+$`; shared-memory read operations for `apple.shm.notification_center`. |
| MAC syscalls | `system-mac-syscall` for policy `vnguard`; policy `Sandbox` only for syscall number 67. |
| Filesystem control | `system-fsctl` for `FSIOC_CAS_BSDFLAGS`. Explicit `system-fcntl` denial for commands 80 (`F_MAKECOMPRESSED`) and 110 (`F_TRANSFEREXTENTS`), which upstream identifies as mutations possible through read-only FDs. |
| Terminals/devices | `pseudo-tty`; the upstream `/dev/ptmx`, `/dev/ttys*`, `/dev/tty`, `/dev/fd`, `/dev/null`, `/dev/zero` rules. `file-ioctl` for PTY devices and `/dev/dtracehelper`. The runner supplies pipes and null stdin, not a terminal session. |
| Sandbox extensions | File read and read/write classes for `com.apple.app-sandbox.read` and `com.apple.app-sandbox.read-write`; PTY extension `com.apple.sandbox.pty`. No extension tokens are supplied by this runner. |
| Socket class with network on | `system-socket` limited to `AF_SYSTEM`, protocol 2; general inbound/outbound network rules then apply. |

Allowed `sysctl-read` exact names:

```text
hw.activecpu hw.busfrequency_compat hw.byteorder hw.cacheconfig
hw.cachelinesize_compat hw.cpufamily hw.cpufrequency_compat hw.cputype
hw.l1dcachesize_compat hw.l1icachesize_compat hw.l2cachesize_compat
hw.l3cachesize_compat hw.logicalcpu_max hw.machine hw.model hw.memsize
hw.ncpu hw.nperflevels hw.packages hw.pagesize_compat hw.pagesize
hw.physicalcpu hw.physicalcpu_max hw.logicalcpu hw.cpufrequency
hw.tbfrequency_compat hw.vectorunit machdep.cpu.brand_string
kern.argmax kern.hostname kern.maxfilesperproc kern.maxproc
kern.osproductversion kern.osrelease kern.ostype kern.osvariant_status
kern.osversion kern.secure_kernel kern.sysv.semmns kern.usrstack64
kern.version sysctl.proc_cputype vm.loadavg
```

Read prefixes: `hw.optional.arm.`, `hw.optional.armv8_`, `hw.perflevel`, `kern.proc.pgrp.`, `kern.proc.pid.`, `net.routetable.`. Network on additionally allows the regex `^net.routetable`. The only `sysctl-write` allowance is `kern.grade_cputype` (upstream documents this as CPU-info querying classified as write).

Two boundary qualifications matter: network off still permits outbound to the **local syslog socket** `/private/var/run/syslog`, and the minimal profile includes system directories, framework executable mappings and special devices. It is not an empty filesystem plus scratch. The copied resources are the complete file-rule inventory. These are inherited Codex allowances, not new GUI/Automation authority.

## 4. Test results

The tests used real `/usr/bin/sandbox-exec`, temporary synthetic files/processes and a test-owned loopback listener. No outside network requests, live model calls or hardware opt-ins were used for boundary testing. The native-profile regression assertion compares home-path spellings used by the existing profile; command fixtures use a synthetic `HOME` and do not read real home contents or credentials.

The initial sandbox availability probe inside the agent sandbox failed with `sandbox_apply: Operation not permitted`. Required boundary runs then ran through approved execution **outside that enclosing sandbox**, without changing the generated policy. The fixture caches one startup probe per test host and explicitly skips if nested Seatbelt is unavailable. **Zero new tests were skipped in the reported runs.**

Fresh derived data: `/private/tmp/oko-step3-derived-20261117`. The broken shared `oko-integration-derived-data` cache was not used.

Focused build and tests:

```sh
xcodegen generate --spec project.yml
xcodebuild test -project Oko.xcodeproj -scheme Oko -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath /private/tmp/oko-step3-derived-20261117 \
  -parallel-testing-enabled NO \
  -only-testing:OkoTests/CommandRunnerTests \
  -only-testing:OkoTests/CommandSandboxTests \
  -only-testing:OkoTests/ResourcePermissionTests CODE_SIGNING_ALLOWED=NO
```

**52 passed, zero failures/skips**: 13 runner, 17 sandbox and 22 unchanged permission tests. Log: `/private/tmp/oko-step3-focused.log`; result: `Logs/Test/Test-Oko-2026.11.17_00-51-56-+0530.xcresult` under derived data.

Ten consecutive repetitions, relaunching the test host between iterations:

```sh
xcodebuild test-without-building -project Oko.xcodeproj -scheme Oko \
  -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath /private/tmp/oko-step3-derived-20261117 \
  -parallel-testing-enabled NO \
  -only-testing:OkoTests/CommandRunnerTests \
  -only-testing:OkoTests/CommandSandboxTests \
  -test-iterations 10 -test-repetition-relaunch-enabled YES \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 30 \
  -maximum-test-execution-time-allowance 30 CODE_SIGNING_ALLOWED=NO
```

**300 passed, zero failures/skips** (30 tests × 10). Log: `/private/tmp/oko-step3-repeat.log`; result: `Logs/Test/Test-Oko-2026.11.17_00-52-53-+0530.xcresult`. Each iteration included 30 consecutive child launches with exact before/after FD counts and successful leader-reap assertions.

Coverage includes every numbered brief case, plus absent protected roots, overlapping grants, nested metadata, logical/resolved symlink denies, root/ancestor rename protection and external ancestor rebinding, zero/odd output caps, an infinite output flood, concurrent admission and shutdown/reuse behavior. The default-tool test starts sh, zsh, env, ls, cat, git and Python and creates/removes a file inside synthetic `TMPDIR`.

Full automated integration:

```sh
COMPANION_TEST_DERIVED_DATA=/private/tmp/oko-step3-derived-20261117 \
  scripts/test-integration.sh automated
```

**Passed:** 770 Swift tests selected, **759 passed, 11 skipped, zero unexpected failures**; **63 Python tests passed** (11 timeline, 29 reliability, 23 P3 contract tests). All 30 new tests ran and passed here as well. Log: `/private/tmp/oko-step3-integration.log`; result: `Logs/Test/Test-Oko-2026.11.17_00-54-57-+0530.xcresult`.

The 11 skips are existing opt-ins: one live harness benchmark, four visible native-UI checks, three real Parakeet recognition checks, two real Phonon synthesis checks and one Juniper gain-fixture regeneration. None are sandbox skips. The existing `SpokenResponseFormatterTests.testStreamingTableWithLateHeaderPipeIsAKnownLimitation` produced its declared expected failure; this was not changed or counted as an unexpected failure.

Additional checks: generated Xcode project; `git diff --check`; `bash -n scripts/test-integration.sh`; `plutil -lint Oko.xcodeproj/project.pbxproj`; byte comparisons of all three copied policy bodies and the Apache license against the fetched tag. The integration script also passed its generated design-token, icon and signature-kit checks.

## 5. Known limits and unproven behavior

- A crash of the Oko parent can leave a command running, still sandboxed. Codex's parent-death signal implementation is Linux-only; the macOS path is a no-op.
- A descendant can leave the process group with `setsid`/`setpgid`. The test proves it retains filesystem restrictions. Group Stop cannot guarantee termination of a deliberately escaped descendant. This is a containment boundary, not a daemon/session manager.
- The real process-tree test proves cancellation and cleanup for the tested cooperative parent/child/grandchild tree; separate tests prove SIGKILL escalation against ignored TERM and cleanup of a background pipe holder. They do not prove behavior under every malicious fork race or OS refusal to signal/reap.
- Output memory is bounded; command memory, CPU, disk usage, child count and local IPC side effects are not quota-limited. Drain expiry means more output may exist beyond the captured/dropped-byte count, which counts bytes actually read. Invalid UTF-8 and truncated character boundaries are presented with replacement characters.
- The inherited Mach/device allowances are substantial. No test exercised Accessibility, screen capture, microphone or Automation from a signed Oko host; doing so could require permissions/prompts and is outside this no-call-site step. The profile has no GUI authority grant and explicitly denies Apple Events, but this report does not claim a full TCC/confused-deputy penetration test. No assertion is made about arbitrary future macOS versions.
- Signal EPERM fallback, rare wait/read errors, allocation failure, missing system `sandbox-exec` and missing packaged policy resources were reviewed but not fault-injected. Invalid/unresolvable policies and missing/non-executable requested programs were exercised without unsafe system mutations.
- `sandbox-exec` wrapping means a program removed/replaced between preflight and exec, a malformed executable, or a runtime profile-application failure can be reported as the wrapper's exit with stderr instead of a preflight start failure. Such failure never triggers an unsandboxed retry.
- Step 2's signed voice/Stop acceptance remains pending as noted in Fable's brief. This step does not resolve it or change the installed application.

## 6. What steps 4 and 5 need to know

Step 4 has a reusable, single-command `CommandRunner` and typed result with partial output for every normal cancellation/timeout. The runtime will own the runner and await `shutdown()`. Timeout and output cap remain tool-schema decisions. Pinned Codex result formatting, the distinction between Stop/timeout/signal, combined stream ordering and drain warnings remain visible at that boundary. There is no incremental UI output or interactive session API.

The normal request inputs are the scratch cwd, `CommandSandboxPolicy.environment(settings:)` and `CommandSandboxPolicy.standard(settings:)`. No permission-snapshot translation exists yet. Step 5 will map approved Oko folder/network values into that policy while preserving shared denies and their precedence. Protected folders cannot be reopened by a parent or exact grant. Symlinked writable grants fail closed; denied missing paths are supported. Sandbox denial diagnosis and permission requests remain step 5.

The copied policy resources are packaged as the `HarnessSandbox` folder in the main bundle. They and their licenses need to stay present when app packaging changes. No model can execute a command until the separately reviewed step-4 wiring is built.

## 7. Commands that could not be run

None for the implemented step. The required tests were run outside the enclosing agent sandbox through approved execution; no terminal handoff is needed. Hardware/signed-GUI testing and model/tool integration were intentionally not run because they are outside step 3.
