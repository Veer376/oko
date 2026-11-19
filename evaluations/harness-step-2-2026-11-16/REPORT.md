# Harness step 2

## Status

The custom Responses turn loop and independent Sign in with ChatGPT flow are implemented on `codex/custom-harness`. The user authorized this sign-in implementation and subsequently reported that the installed harness is up and running. This confirms the user-reported live result; Stop mid-answer followed by a successful new answer has not been specifically confirmed. Step 2's physical acceptance remains pending: the signed app must answer a spoken question through OpenAI, stop mid-answer, and answer again. Step 3 has not started.

Codex remains the source default. `OKO_HARNESS=1` selects the custom runtime in Debug builds. That runtime sends directly to `https://api.openai.com/v1/responses`; it does not run Codex or a local inference model.

## Implemented

- One main-actor owner for the active request, transcript and projected history. It conforms to the existing main-actor `CodexRunning` protocol; request encoding and image reads run off that actor.
- Streaming assistant items enter the existing panel and speech pipeline. Commentary stays separate from the final answer. Reasoning summaries are display-only; host-action fences cannot act.
- Stable instructions and an empty tool list. Completed raw response items, including encrypted reasoning, are appended unchanged. Each request contains the successful history plus the new user message. No tool executes.
- Images are embedded once. Follow-ups still work after the original screenshot is removed. Failed/interrupted turns remain visible but do not enter later model requests. New chat and quit discard harness history without changing saved native Codex chats.
- Independent browser authorization using the documented dynamic client registration, stable installation host ID, fresh state/nonce/PKCE and an IPv4 loopback callback. Returning registrations reuse their client IDs. The ID token's RS256 signature, issuer, audience, expiry, nonce and returning subject are verified before credentials are installed.
- Separate registrations remain distinct even with identical email addresses. Switching stops active work and starts a new chat; the old registration remains intact until the new identity is verified. Declined consent and missing plan permission do not authorize inference.
- Oko owns `~/Library/Application Support/MacVoiceCompanion/Harness/accounts.json`. Files are atomically replaced with owner-only permissions; the directory is `0700`, files `0600`, and a lifetime advisory lock excludes competing Oko processes. The native command permission profile denies access to this directory. Credentials are never logged or passed to Codex.
- Refresh is serialized and rotating tokens are replaced together. Confirmed invalid refresh tokens are cleared; temporary network failures preserve credentials. Sign-out waits for rotation, attempts remote revocation with bounded retry, clears the selected tokens, and retains registration/host identifiers. Unconfirmed remote revocation is reported. Shutdown waits for in-flight rotation/sign-out.
- The selected account's public model catalog is checked before inference. The preferred model is used if available, otherwise the first visible model; reasoning is sent only if advertised. A temporary catalog failure keeps the verified account available for retry/sign-out.
- Account/onboarding controls provide Continue with ChatGPT, saved account selection, cancellation and sign-out. Account settings open after login, show plan usage and link to ChatGPT usage settings. A first-use notice explains plan usage.

Protocol references: [registration and sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in), [accounts and refresh](https://developers.openai.com/siwc/token-sharing-open-source/profiles-and-sessions), [models and inference](https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference), and [OIDC discovery](https://auth.openai.com/.well-known/openid-configuration). This is a local development implementation; broad distribution eligibility is not decided by this change.

## Files

Added for step 2:

- `Sources/Agent/Harness/OkoAgentRuntime.swift`, `HarnessTurnInput.swift`, `HarnessTurnOutput.swift`, `HarnessLaunch.swift`.
- `Sources/Agent/Harness/Auth/ChatGPTAuthorization.swift`, `ChatGPTCallback.swift`, `ChatGPTCredentials.swift`, `ChatGPTIdentity.swift`.
- `Tests/Agent/Harness/OkoAgentRuntimeTests.swift`, `Tests/Agent/Harness/Auth/ChatGPTAuthorizationTests.swift`.

Updated:

- `Sources/Agent/Harness/Transport/ModelRequest.swift` and `ModelStreamParser.swift`: optional catalog-driven reasoning and explicit missing-authorization error.
- `Sources/Agent/AgentInstructions.swift`: shared response text and tool-free instructions.
- `Sources/Agent/CodexAppServer.swift`: worker selection and harness history isolation.
- `Sources/Agent/CodexAccount.swift`, `CodexRuntime.swift`, and `Sources/Permissions/ResourcePermissions.swift`: typed account translation and credential protection.
- `Sources/AppCoordinator.swift`: runtime/account ownership, onboarding and cancellation integration.
- `Sources/Presentation/AccountSettingsView.swift`, `CodexAccountStore.swift`, `NotchOnboarding.swift`, `SettingsView.swift`: runtime-specific account controls and accurate model/plan display.
- `Tests/Agent/Harness/Transport/ModelClientTests.swift`, `SpeechCoordinatorTests.swift`, `CodexAccountTests.swift`, `ResourcePermissionTests.swift`.
- `scripts/test-integration.sh`, generated `Oko.xcodeproj/project.pbxproj`, `README.md`, `docs/HARNESS_PLAN.md`, `docs/INTEGRATION_TESTING.md`, `docs/product/PRIVACY.md`, and this report.

`project.yml` already recursively includes Sources and Tests. No dependency or build configuration change was needed. Existing unrelated changes, including the voice prompt, Parakeet evaluation and separate Claude worktrees, were preserved.

## Validation

Focused command:

    xcodebuild test -project Oko.xcodeproj -scheme Oko -configuration Debug \
      -destination 'platform=macOS,arch=arm64' \
      -derivedDataPath "$TMPDIR/oko-harness-focused.Ayosco" \
      -disableAutomaticPackageResolution -parallel-testing-enabled NO \
      -only-testing:OkoTests/ChatGPTAuthorizationTests \
      -only-testing:OkoTests/CodexAccountTests \
      -only-testing:OkoTests/OkoAgentRuntimeTests \
      -only-testing:OkoTests/ResourcePermissionTests \
      -only-testing:OkoTests/NotchOnboardingTests CODE_SIGNING_ALLOWED=NO

All 66 focused cases passed. They include 15 authorization cases using generated RSA signatures, synthetic credentials/HTTP responses, and a real localhost callback. They cover invalid identity/state, declined/missing consent, cancellation, same-email registrations, catalog recovery, single-flight refresh, terminal versus temporary refresh failure, rotating-token revocation and shutdown. No live account or inference was used.

Required full integration command:

    COMPANION_TEST_DERIVED_DATA="$TMPDIR/oko-harness-focused.Ayosco" scripts/test-integration.sh automated

Full integration result: **740 XCTest cases, 729 passed, 11 opt-in skips, zero failures; all 63 Python tests passed**. This includes the default-Codex regression suite and all offline step 0/1, step 2 and authorization suites. Log: `/private/tmp/oko-harness-auth-integration.log`.

The derived-data directory is the clean harness folder, not the known broken shared integration cache. `git diff --check` and `bash -n scripts/test-integration.sh` pass.

## Installed build

Signed build passed:

    xcodebuild build -project Oko.xcodeproj -scheme Oko -configuration Debug \
      -destination 'platform=macOS,arch=arm64' \
      -derivedDataPath "$TMPDIR/oko-harness-focused.Ayosco" \
      -disableAutomaticPackageResolution \
      CONFIGURATION_BUILD_DIR=/private/tmp/oko-harness-auth-signed.d5dDo5/Debug \
      CODE_SIGNING_ALLOWED=YES

Build log: `/private/tmp/oko-harness-auth-signed-build.log`.

Installed at `/Applications/Oko.app` and launched with `OKO_HARNESS=1`. The previous app was closed before replacement. Deep/strict signature verification passed for the candidate, installed app and rollback copy; designated requirements match. The installed executable and Debug library match the candidate's SHA-256 hashes. No TCC setting was changed.

Native accessibility inspection of the installed app confirmed **Connect ChatGPT to use Oko** and the **Continue with ChatGPT** button in onboarding. The browser login was not started; the user will perform it. This verifies the installed sign-in surface, not live OAuth or inference.

The prior signed app is preserved at `/private/tmp/oko-harness-auth-signed.d5dDo5/previous-Oko.app`; the original pre-step-2 rollback remains at `/private/tmp/oko-step2-signed.nlj1cu/previous-Oko.app`.

## Limits and departures

- The existing `CodexRunning` seam requires a main-actor owner. A main-actor class implements it rather than adding a second mutable adapter.
- The tool-free prompt does not inherit native tool execution/insert instructions. Response styles still come from the existing prompt owner.
- An earlier, unrequested local-inference test detour was removed. Its results are not OpenAI acceptance evidence; no local model endpoint or fallback remains.
- The initial credential permission covered the benchmark only. The subsequent explicit request authorized this separate Oko sign-in flow. The app owns new SIWC credentials; neither Codex credential home is read or modified by the harness.
- Aryaveer reported the installed harness is up and running after the login handoff. This follow-up did not independently record browser consent, a live OpenAI model turn or microphone/speaker acceptance. Stop/recovery remains unconfirmed; step 3 has not started.
- Changes are committed in focused groups on `codex/custom-harness`; nothing is pushed.
