# Privacy: what Oko does today

Updated 22 December 2026. This describes current data flows; it is not a guarantee of complete security or a published legal privacy policy.

## What leaves the Mac

- Requests, attached context and tool results go to the provider of the chosen model: OpenAI's Responses API under the user's own ChatGPT account, or Anthropic's Messages API with the user's own key. Each request carries the chat so far and the list of what Oko remembers. Requests to OpenAI set `store: false`. A new chat drops the old history from later requests. Both companies process and keep what they receive according to their own terms.
- **A request spoken while holding ⌘⌥ always sends a picture of the current window** (a JPEG, at most 1024 pixels on its long side), with the focused field's text and any selected text when macOS makes them available. There is no setting to turn this off. A hands-free request in [live mode](../voice/LIVE_MODE.md) sends none of it, only the words. A screenshot sent from an iPhone ([handoff](../context/IPHONE_HANDOFF.md)) goes the same way (at most 1280 pixels), in place of the window.
- Only the newest request's screenshots are sent again on later requests in the same chat. Earlier ones are replaced by a one-line note that names the screenshot's file on this Mac. The agent can open that file again with its `view_image` tool, which sends the picture once more.
- Setup fetches the voice models from Hugging Face. No audio or speech text goes there. External tools and websites receive the data used in their operations, and a canvas can load pictures and media from other sites.
- A command the agent runs has the user's own access to the Mac and nothing checks it first (see [command execution](../execution/README.md)), so it can read any file the user can, Oko's own included, and what it prints goes to the model.

## What stays on the Mac

Everything is in `~/.oko`, except the choices made in Settings, which macOS keeps with the app's preferences.

- **Voice.** Parakeet transcribes on the Mac and Phonon speaks on the Mac. A recording is a temporary file while it is read, and is deleted then.
- **Chats** are kept in `History` until they are deleted, together with the pictures that were sent in them (`History/media`). The app has no button to delete a chat yet. Removing the folder `History` removes all of them.
- **Screenshots** as they were taken are in `scratch/Attachments`. One that is older than 24 hours is removed when the next one is saved.
- **Sign-in.** ChatGPT registrations and tokens are in `harness/accounts.json`, a Claude key in `providers/claude-api-key`. Only the user can read these files (`0600`). Oko owns refresh and attempts remote revocation on sign-out; it reports if remote revocation cannot be confirmed. Sign-out removes that registration's local tokens and retains its client/account mapping and the installation host ID.
- **Memories** and saved Always grants. Grants for one chat remain in memory until Oko quits.
- **Diagnostics** start with the app and cannot be switched off. They keep operational metadata for up to seven days, and the text of requests, answers and tool results for up to 24 hours. Recognized credentials are removed from that text, but not everything private can be recognized. Microphone audio and pictures are not kept. Settings can delete the text. Nothing is uploaded; treat an exported file as private.

Resource consent is documented in [Permissions](PERMISSIONS.md) and [implementation status](PERMISSIONS_IMPLEMENTATION.md). Both describe the sandbox for commands, which is gone.
