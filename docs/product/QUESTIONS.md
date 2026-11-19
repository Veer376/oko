# Open engineering, product and release questions

## Architectural unknowns
- Which runtime wins for non-coding Mac questions, screenshot reasoning, multi-step actions and interruption/recovery: Codex, LangGraph or a hybrid? Do not infer from framework popularity.
- What should be the V0 STT and TTS provider under acceptable latency and local/privacy constraints? Native Apple versus cloud can be measured.
- Can the agent view screenshots by scoped local path without impractical delays or sandbox failure? Direct-image input already works in a protocol spike.
- What is minimum thread persistence necessary to survive restart without confusing app/surface context?
- How do non-activating panel, hotkey, mic and ScreenCaptureKit behave across Spaces and multiple displays?
- Can already-authenticated Codex be embedded in a distributable signed app for users with separate accounts and suitable usage terms?
- How does the reference OpenClicky app perform in normal repeated use, beyond what code inspection demonstrates?

## Product uncertainty
- Who benefits enough to adopt this instead of HeyClicky, Wispr, Raycast or another assistant?
- Is the compelling hook quick screen Q&A, reliable Mac actions, uninterrupted work delegation or a different repeated workflow?
- Does cursor-adjacent UI aid attention or distract? Keep visual styling lightweight and measurable.
- What failure rate, first-response time and privacy behavior are acceptable for real use?
- User must make the final market positioning and brand call from exposure; research cannot provide certainty.

## Release gates
- Signed/notarized Mac app, installation/updates, permission onboarding.
- OAuth or permitted account-based access, credentials in secure storage, user-specific usage quotas, model gateway if necessary.
- Privacy policy and verifiable capture/storage/transmission behavior.
- Crash reports and opt-in diagnostics without raw screenshots/audio.
- Domain/name availability and trademark checks; no name selected yet.

## Startup thesis (to test, not assert)
An existing competitor is not an automatic disqualifier: the market may be real. Nor does replication alone establish a differentiated startup. Measure whether our companion is observably more reliable at understanding the correct context, managing interruptions, choosing the right capabilities, and finishing tasks without disrupting the user's desktop. A clone is useful as a learning benchmark; a differentiated repeat-use workflow must earn investment.

## Outside project scope
This experiment must not silently replace or interrupt existing paid client work or Venture Lab work acquisition. Treat it as a bounded, reversible probe and publish findings rather than only building privately.
