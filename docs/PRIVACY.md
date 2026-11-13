# Privacy — current prototype behavior

Updated 13 November 2026. This describes current data flows; it is not a guarantee of complete security or a published legal privacy policy.

- Requests, attached context and tool results enter the selected model's context. A cloud model provider receives that content for processing. A file permission controls access on the Mac; it does not promise that content read for the task stays on the Mac.
- Parakeet transcribes on the Mac; Phonon synthesizes on the Mac. Initial voice setup fetches model files, and does not send audio or speech text to the model host. Final transcripts submitted as requests follow the agent data flow above. External tools and websites receive the data used in their operations.
- Oko and its local Codex runtime retain local preferences, conversation state/history and saved Always grants. This-chat grants remain in memory until Oko quits.
- Diagnostics ordinarily collect operational metadata. Explicit diagnostic content capture can also record interaction text and microphone audio. Treat exported captures as potentially private.
- Oko protects its permission and credential files from native agent commands. This does not control a provider's retention, processing or security practices; review the selected provider's terms for those details.

Resource consent and security limits are documented in [Permissions](PERMISSIONS.md) and [implementation status](PERMISSIONS_IMPLEMENTATION.md).
