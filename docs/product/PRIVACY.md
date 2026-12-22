# Privacy: what Oko does today

Updated 22 December 2026. This describes current data flows; it is not a guarantee of complete security or a published legal privacy policy.

## What leaves the Mac

- Requests, attached context and tool results go to the provider of the chosen model: OpenAI's Responses API under the user's own ChatGPT account or with their own API key, or Anthropic's Messages API with their own key. While a ChatGPT plan is connected, the OpenAI key is not used. Each request carries the chat so far and the list of what Oko remembers. Requests to OpenAI set `store: false`. A new chat drops the old history from later requests. Both companies process and keep what they receive according to their own terms.
- **Everything asked by voice sends a picture of the whole display** (a JPEG, at most 1024 pixels on its long side). It is the display the front window is on, with every window that can be seen there. Oko's own windows are left out, except an open drawing. With the picture go the name of the app in front, the title of its window, the file path or web address it shows, the text of the focused field and any selected text, when macOS makes them available. The text of a password field is left out. There is no setting to turn any of this off. A typed request takes no picture, unless the user attaches one.
- In [live mode](../voice/LIVE_MODE.md) Oko captures all this when the keys are pressed, and again each time the user pauses while talking. Only the newest capture is sent; the earlier ones are deleted. While nobody talks, nothing is captured.
- When Oko guides the user through steps, it captures and sends all this again after each finished step, without a new request.
- A screenshot sent from an iPhone ([handoff](../context/IPHONE_HANDOFF.md)) goes in place of all this (at most 1280 pixels).
- Only the newest request's screenshots are sent again on later requests in the same chat. Earlier ones are replaced by a one-line note that names the screenshot's file on this Mac. The agent can open that file again with its `view_image` tool, which sends the picture once more.
- Setup fetches the voice models from Hugging Face. No audio or speech text goes there. External tools and websites receive the data used in their operations, and a canvas can load pictures and media from other sites.
- A command the agent runs has the user's own access to the Mac and nothing checks it first (see [command execution](../execution/README.md)), so it can read any file the user can, Oko's own included, and what it prints goes to the model.

## What stays on the Mac

Everything is in `~/.oko`, except the choices made in Settings, which macOS keeps with the app's preferences.

- **Voice.** Parakeet transcribes on the Mac and Phonon speaks on the Mac. A recording is a temporary file while it is read, and is deleted then.
- **Chats** are kept in `History` until they are deleted, together with the pictures that were sent in them (`History/media`). The app has no button to delete a chat yet. Removing the folder `History` removes all of them.
- **Screenshots** as they were taken are in `scratch/Attachments`. One that is older than 24 hours is removed when the next one is saved.
- **Sign-in.** ChatGPT registrations and tokens are in `harness/accounts.json`, API keys in `providers/claude-api-key` and `providers/openai-api-key`. A key is sent only to the company it belongs to. Only the user can read these files (`0600`). Oko owns refresh and attempts remote revocation on sign-out; it reports if remote revocation cannot be confirmed. Sign-out removes that registration's local tokens and retains its client/account mapping and the installation host ID.
- **Memories** and saved Always grants. Grants for one chat remain in memory until Oko quits.
- **Diagnostics** start with the app and cannot be switched off. They keep the text of requests, answers and tool results for up to 24 hours, operational metadata for up to seven days, and a short record of each answer (times, model and outcome, no text) for up to 90 days. Recognized credentials are removed from that text, but not everything private can be recognized. Microphone audio and pictures are not kept. Settings can delete the text. Nothing is uploaded; treat an exported file as private.

Resource consent is documented in [Permissions](PERMISSIONS.md) and [implementation status](PERMISSIONS_IMPLEMENTATION.md). Both describe the sandbox for commands, which is gone.
