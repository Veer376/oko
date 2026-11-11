# Native notch signature — 11 November 2026

The native notch now reads the real conversation, keeps its reading height while engaged and edits the panel's existing draft. The `/` menu replaces the thread inside that exact viewport. Request decisions retain their existing owners: a receipt is displayed only after an explicit outcome, and approval appears only after a grant commits.

[Native motion preview](native-motion.mp4) — nine seconds, 270 native-rendered frames showing the seven eye expressions and six live icon loops. This is a synthetic fixture, not a screen recording of the installed app.

| Native fixture | What to look for |
| --- | --- |
| [Composer](composer.png) / [commands](commands.png) | Same outer size. No focus border, slash key or answer buttons. |
| [Spoken follow-up](voice-follow-up.png) | Earlier question and answer stay visible; the provisional word has lower emphasis. |
| [Access](access-request.png) | This chat is primary. Always and Not now are distinct. |
| [Question](question.png) / [receipt](receipt.png) | One shared answer draft. Submission exchanges the form for its receipt, retires the amber cue, and keeps the composer in place. |

| Check | Result |
| --- | --- |
| `scripts/test-integration.sh automated` | 662 XCTest cases, 3 opt-in skips, 0 failures; 63 Python tests passed. Includes native composer Return/IME, request form/receipt, and retained panel editor tests. |
| `swift test --package-path Packages/MVCIsland` | 65 cases, 1 optional burst recording skipped, 0 failures. Includes 788 eye-outline comparisons with the JS engine and held-height/reader-identity checks. Repeated after wiring local pointer gaze and pausing the hidden shoulder. |
| `swift test --package-path Packages/DynamicNotchKit` | 8 passed, covering native backing geometry, focus and transition cancellation. |
| `generate-design-tokens.py --check`, `generate-signature-icons.py --check` | Both generated outputs match their sources. |
| Signed Debug candidate | `build/notch-signature-2026-11-11/Companion.app`. Deep/strict verification passed. Its designated requirement matches `/Applications/Companion.app`; all four Geist faces are packaged locally. |
| Installed and relaunched | On 11 November, the user approved quitting and replacing `/Applications/Companion.app`. The installed executable and both dylibs match the staged bundle byte for byte. The new process reported a fresh main-actor heartbeat and image UUID `6DDC0EBC-CFC6-394E-B625-FA08DB628ED3`, matching the installed executable. Diagnostics began a new capture session. The prior signed bundle is retained at `build/notch-signature-2026-11-11/rollback-20261111-111757Z/Companion.app`. |

During an earlier full run the retained-panel test received unexpected text while its window was key. The focused rerun and both subsequent full XCTest runs passed. The source of that input was not established. The current integration wrapper also removes a stale Python worker-test pattern: the repository contains no matching tests and this interpreter exits nonzero on empty discovery.

Hardware hover, external-app focus handoff, physical text dragging, actual accessibility settings, and live audio remain separate acceptance checks. Speaking animation follows playback activity; a measured playback amplitude is not available.
