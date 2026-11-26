# Parked prompt items

Things [prompts.md](../../Sources/Agent/prompts.md) should cover but that are not ready to be written. Each entry names what must be known first. Remove an entry once its rule is in the prompt.

## What Oko says during a long task

**Today:** the prompt has no rule for speech while tools are running. It describes only the final reply.

**Case:** "Find this year's invoices and merge them into one PDF" takes several commands. The user is listening and looking at their screen. They hear either silence until the end, or whatever the model happens to write between tool calls.

**Why it matters:** in a voice product, long silence reads as a hang, and unplanned chatter reads as noise. The prompt should decide which words, if any, are worth saying while work is in progress.

**Before writing the rule:** find out whether text the model writes before a tool call is spoken aloud, shown only, or dropped. The rule differs in each case, so the wording cannot be chosen until this is traced in the narration and speech path.
