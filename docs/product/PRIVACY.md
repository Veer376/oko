# Privacy — current prototype behavior

Updated 28 November 2026. This describes current data flows; it is not a guarantee of complete security or a published legal privacy policy.

- Requests, attached context and tool results are sent to OpenAI's Responses API under the user's own ChatGPT account. Each request carries the chat so far with `store: false`; starting a new chat drops that history from later requests.
- **A voice request always sends a picture of the current window** (a JPEG, at most 1024 pixels on its long side), with the focused field's text and any selected text when macOS makes them available. There is no setting to turn this off. A screenshot sent from an iPhone ([handoff](../context/IPHONE_HANDOFF.md)) is sent the same way (at most 1280 pixels), in place of the window. Only the newest request's screenshots are sent again on later requests in the same chat; earlier ones are replaced by a one-line note that names the screenshot's file on this Mac. The agent can open that file again with its `view_image` tool, which sends the picture once more. The file is kept for 24 hours.
- Account registrations and tokens are stored in `accounts.json` in Oko's `Harness` folder, written atomically with owner-only (`0600`) permissions. Oko owns refresh and attempts remote revocation on sign-out; it reports if remote revocation cannot be confirmed. Sign-out removes that registration's local tokens and retains its client/account mapping and the installation host ID.
- Parakeet transcribes on the Mac; Phonon synthesizes on the Mac. Initial voice setup fetches model files, and does not send audio or speech text to the model host. Final transcripts submitted as requests follow the agent data flow above. External tools and websites receive the data used in their operations.
- Oko retains local preferences, conversation state/history and saved Always grants. This-chat grants remain in memory until Oko quits.
- Diagnostics ordinarily collect operational metadata. Explicit diagnostic content capture can also record interaction text and microphone audio. Treat exported captures as potentially private.
- A command the agent runs has the user's own access to the Mac and nothing checks it first (see [command execution](../execution/README.md)), so it can read any file the user can, Oko's own included. OpenAI processes and retains the requests it receives according to its own terms and policies.

Resource consent and security limits are documented in [Permissions](PERMISSIONS.md) and [implementation status](PERMISSIONS_IMPLEMENTATION.md).
