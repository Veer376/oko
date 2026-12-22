# Launch checklist

> The plan of 11 November 2026 for a public download. Some of it has changed since: Oko's own harness replaced Codex, Oko also takes API keys, and the source code comes first. The [README](../../README.md) says what works today.

Written 11 November 2026. This is the single ordered list from today's build to a public download. It is a plan, not a record of work done: nothing below is implemented unless ticked. Facts under "today" were read from the source on branch `website-signature` at `8e502af`.

Detail and reasoning live in the older documents and are not repeated here: [launch readiness](LAUNCH_READINESS.md), [signature contract](../../Design/SIGNATURE.md).

The rule for every item: **the less the better.** Remove or hide before polishing. Nothing new is added for launch unless a step here needs it.

## Decided

- Free first release. Each user signs in with their own ChatGPT account. No account with us.
- Apple Silicon only.
- Speech is local only. Qwen is removed; Parakeet listens, Phonon speaks.
- Codex is the only agent runtime.
- Small private beta before public.
- Distribution is outside the Mac App Store.
- The two speech models download when the user enables voice. The current manifest lists about 632 MB for Parakeet and 136 MB for Phonon, including one voice.
- No Ollama and no API connections.
- macOS only. Windows is a later, separate build.

## 0. Decisions still open

These block later steps. Each is one answer.

- [x] **Choose the public name and domain.** Oko at [withoko.com](https://withoko.com/).
- [ ] **Check the final name for trademark conflicts** before public launch.
- [x] **Register the domain.** `withoko.com` is registered at GoDaddy and connected to Vercel.
- [ ] **Choose the release bundle ID.** Keep it stable across future display name changes.
- [ ] **The three things we promise.** Proposed 11 Nov, not yet confirmed:
  1. *Explain this.* Ask about what is on screen. Reads only.
  2. *Write this.* Rewrite the selection or draft into the field with the cursor. Ends with Refine and Undo.
  3. *Do this.* One small action in one app, with approval.
  The website, the onboarding task and the beta test all use these three.
- [ ] **Languages.** Phonon speaks English only. Which languages Parakeet hears is not checked. Proposed: launch as English only and say so.
- [ ] **Personal memory: in or out.** Recommended: out. Nothing is built today beyond "preferred name", so leaving it out costs nothing and removes a settings screen, a privacy section and a class of bugs. It is the first thing to add after launch.
- [ ] **Minimum RAM.** Recommended: say "16 GB recommended" until measured, then lower to 8 GB only if a measurement passes. Not measured yet: at rest the app used 71 MB on 11 Nov, but no speech worker was loaded. Measure one full voice turn (app, Parakeet worker, Phonon worker, Codex, computer-use service together). Proposed pass mark: under 1.5 GB in total, and back to rest within a minute.
- [ ] **Which ChatGPT plans work.** With other providers removed, a user whose plan cannot run Codex through our path cannot use the app at all. Test each plan before naming it.

## 1. Cut

Remove from what a user can see. Hide behind a developer flag where our own testing still needs it. "Today" is what the build shows now.

**Speech**
- [x] Parakeet Ultra is the only listener. Live previews and final transcription use one native worker.
- [x] Removed Qwen, Gemini Live, Groq Whisper and ElevenLabs from the speech path.
- [x] Removed Voice settings and all pickers. Phonon speaks in one voice selected by the build.

**Agent**
- [x] Remove Ollama discovery, routing and settings.
- [x] Remove API Connections, the API key manager and the Groq agent bridge.
- [ ] Decide whether the model and thinking pickers stay. Proposed: one default, no picker.

**Settings**
- [x] Remove the "Oko account · Coming soon" row.
- [ ] Remove "Diagnostics always on" and captured voice or content. Replace with one opt-in "Send diagnostics" action (step 9).
- [ ] What remains: preferred name, shortcut, Codex sign-in and usage, window context, computer use and allowed apps, updates, about.

**Code and repo**
- [ ] Delete or archive what the cuts leave unused: provider code, tests, benchmark and evaluation scripts, development credentials.
- [ ] Reconcile the README and setup docs with the cut product.
- [ ] Decide `evaluations/latency-reviews/` (17 MB, untracked): commit or ignore.
- [x] Merge the website design and launch work into `main`: `website-signature` and `codex/oko-website-launch` are included.

Done when: a fresh user sees no setting that names a provider, a model or a key.

## 2. Fix what blocks a stranger

- [ ] Hands-on pass on the signed app: hover, selection and copy, capture and send, interruption, second display, Light and Dark.
- [ ] Stop always works, and the app stays usable after any failure.
- [x] **Send the window screenshot with every request** (Aryaveer's direction, 11 Nov). Done: a voice request sends the window's picture itself (a JPEG, at most 1280 pixels on its long side), with the focused field and any selected text from Accessibility alongside when they are available. Ticked 28 Nov 2026 from the code (`HarnessTurnInput`); the sub-points below were not re-checked. Since 21 November the picture shows the whole display, not one window; Aryaveer kept it so on 22 December.
  - Screen Recording becomes a required permission, so it moves into onboarding.
  - Every request now sends a picture of the window to OpenAI. The privacy page says so. There is no switch to turn it off (Aryaveer's direction, 14 Nov).
  - Keep the Accessibility text: a long selection that runs off the visible window is not in the picture.
  - Measure the added delay per request before and after.
  - This changes what the agent reads, not how it acts. Actions stay on the current driver for launch.
- [ ] **Ask before controlling an app.** Today computer use has an on/off switch and an "Allowed apps" list in Settings. There is no in-the-moment question when the agent wants an app that is not on the list. Add the same card used for files and commands: Not now, Always, This chat. First trace what happens today when the agent reaches for an unlisted app.
- [ ] **Say only what is enforced.** The permission records state that app limits are not proven against other routes, such as scripts that drive another app. Either close that or do not claim it.
- [ ] **Refine and Undo after a write.** Not in the app today. The one new piece of interface proposed for launch.
- [ ] The three promised tasks pass ten times in a row each.

## 3. Package

Today the app only runs on a developer Mac. It expects:

| Piece | Where the app looks today | What a release needs |
| --- | --- | --- |
| Codex | `~/.npm-global`, `~/.local`, Homebrew paths | A pinned version shipped with the app |
| Computer-use service | `~/Library/Application Support/CompanionComputerUse`, started with `/usr/bin/python3`, needs Node.js 24 | Shipped with the app, no system Python or Node |
| Computer-use driver | `/Applications/CuaDriverLocal.app`, a separate app with its own permissions | Decide: inside the app or installed beside it; either way signed by us |
| Speech helpers | `Oko.app/Contents/Helpers` (built and embedded) | Verify in the signed release |
| Speech model packs | `~/Library/Application Support/Oko/VoiceModels` | Verify a clean download, offline speech and reuse on update |

- [ ] **Spike first.** One notarized build that installs on a clean Mac and completes one voice task and one computer-use task. Do this before onboarding; it decides the onboarding steps.
- [ ] Set the release bundle ID, `APP_DISPLAY_NAME` and version numbering. Read the installer label from the built app's `CFBundleDisplayName`.
- [ ] Developer ID certificate, hardened runtime on, entitlements audited. Today: development signing, hardened runtime off. Needs Aryaveer's explicit go-ahead; it resets permissions on his Mac.
- [ ] Ship Codex at a pinned version. Confirm a ChatGPT account signs in and completes a task through our path, on each plan we name.
- [ ] Ship the computer-use service without system Python or Node. On a clean Mac `/usr/bin/python3` only offers to install developer tools.
- [ ] Ship the driver from the pinned `Veer376/cua` fork, signed by us. Work out exactly which app name asks for Accessibility and Screen Recording.
- [x] Verify the two bundled speech workers and pinned model files in a clean signed installation. See [local voice packaging](../voice/LOCAL_VOICE_PACKAGING.md). Working, per Aryaveer, 28 Nov 2026.
- [ ] Accept model setup in the signed build: size, disk check, progress, cancel, retry, integrity check and offline speech.
- [ ] One release script: build, sign every executable, notarize, staple, make the disk image.
- [ ] Updates with Sparkle: signed feed, "Check for Updates", and a tested update from build 1 to build 2 that keeps permissions and history.
- [ ] Start at login: decide, and add the setting if yes.
- [ ] Uninstall: what to delete, and a way to remove models and history.
- [ ] One manifest listing the tested app, Codex, driver and model versions.

Done when: a clean Apple Silicon Mac installs from the disk image, with no developer tools, and completes the three promised tasks.

## 4. Onboarding

Required native setup is implemented in the notch and floating capsule, with no skip or close-to-chat path. See [the native flow and acceptance cases](../ui/NOTCH_ONBOARDING.md). The boxes below track release acceptance on the packaged app. The interactive study is in [`Design/onboarding/`](../../Design/onboarding/README.md).

- [ ] Welcome: the eyes, one sentence, one button.
- [ ] Unsupported Mac: a clear message, not a crash.
- [ ] Sign in to ChatGPT. Handle signed out, expired, limit reached.
- [ ] Accept speech setup on a clean Mac: download or verify both models, with progress.
- [ ] Microphone permission, then a short "say something" test that shows the words.
- [ ] Accessibility and Screen Recording (both required): asked one at a time, each with the exact app name the user will see in System Settings, a button that opens the right pane, and a re-check on return.
- [ ] The shortcut: show it, let the user try it.
- [ ] One real first task from the three promised.
- [ ] Skippable optional steps, resumable after quit, typed-only setup possible.
- [ ] A way back in from Settings ("Set up again").
- [ ] Review permission wording for the packaged app: microphone, screen recording, accessibility. The current microphone and audio strings use Oko.

Done when: a tester reaches a first result alone, including after one denied permission and one interrupted download.

## 5. Macs without a notch

This already works in code. The app does not use DynamicNotchKit's floating mode; it has its own surface (`FloatingEventSurface`): a black rounded shape at the top centre, just under the menu bar. It shows the eyes in a small capsule while something is happening, a wider bar for a cue, and the same conversation card as the notch when opened. A screen with a notch gets the notch; otherwise it appears on the screen under the pointer.

- [ ] Give it a resting state. Today it is hidden when nothing is happening, so there is nothing to hover or click.
- [ ] Check the signature design on it: eyes, cue colours, card, composer.
- [ ] Check: external display, lid closed, full-screen apps, menu bar hidden, multiple displays.
- [ ] Choose which display it lives on.
- [ ] Add these cases to the signature page.

Done when: the three promised tasks pass on a Mac mini or an external display.

## 6. Brand

- [ ] Wordmark with the eyes, once the name is final.
- [ ] App icon in every required size.
- [ ] Disk image background.
- [x] Configure the app display name, permission wording and prompt identity from one build setting.
- [ ] Apply the final name to the website and wordmark.
- [ ] Decide parked items: voice light (in `git stash`), speaking eyes following real playback level.
- [ ] Panel and Settings in the signature design. Proposed: only as far as the cut settings need.

## 7. Website

The Vite site is live at [withoko.com](https://withoko.com/), with GitHub Actions checks and Vercel deployments from the private website repository. The demos are simulations and app downloads remain closed. The ticks below mean "on the page", not "true and final": every app claim still has to be checked against the build.

- [x] What it is, in one line.
- [ ] One real recording of the three promised tasks. Today the page shows three simulations, labelled as such.
- [x] Requirements: Apple Silicon, macOS version, a ChatGPT account.
- [ ] Download button and install steps.
- [x] What stays on the Mac and what is sent to OpenAI. Wording is a draft.
- [ ] Known limits, stated plainly. No "it can only touch what you allow" claim until that is proven.
- [x] Feedback and support contact: [contact@withoko.com](mailto:contact@withoko.com), linked in the footer, notch navigation and privacy page.
- [x] Host the website and connect `withoko.com`; `www` redirects to the main domain.
- [ ] Host the update feed and the disk image.
- [ ] Decide analytics: none, or privacy-respecting download counts only.

## 8. Legal

Drafted from the real data flows, then reviewed by a lawyer before public launch.

- [ ] Privacy policy: speech stays local; prompts, selected text and screenshots go to OpenAI under the user's own account; what we collect (proposed: nothing by default).
- [ ] Terms of use.
- [ ] Third-party licences page: Codex, the driver fork, Parakeet, Phonon, FluidAudio, Geist, DynamicNotchKit, MarkdownUI, cmark, SwiftMath.
- [ ] Confirm OpenAI's terms allow shipping Codex inside another app and signing in this way.
- [ ] Trademark check on the final name.

## 9. Private beta

- [ ] Freeze one build. Record its versions.
- [ ] A feedback channel: one email address and one "Send diagnostics" action that shows what it sends.
- [ ] Five to ten people. First few assisted, the rest alone. Include one 8 GB Mac and one Mac without a notch.
- [ ] Track: installed, reached first result, used again, why they stopped.
- [ ] One list of failures, each tied to a build.
- [ ] Ship at least one update to the testers through the updater.

Blocks going public: acting on the wrong window, repeating an action silently, losing data, a hang, or a permission claim that is not true.

## 10. Publish

- [ ] Fix what the beta found.
- [ ] Lawyer review done; pages live.
- [ ] Final build signed, notarized, uploaded; update feed live.
- [ ] Known issues and a support guide on the site.
- [ ] A way to pause downloads and roll back if something serious appears.
- [ ] Announce.

## Not in this launch

Windows, drawing and pointing on the screen (the HeyClicky-style layer), scheduling and unattended work, multiple agents, browser-extension automation, cloud speech, other model providers, our own accounts or billing, continuous screen capture, automatic memory, an isolated second desktop, Intel Macs.
