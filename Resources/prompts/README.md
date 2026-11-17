# Oko prompt contract

[agent.md](agent.md) is the shared agent prompt and the default response style. [voice.md](voice.md) is the voice identity, tone, and response style. Edit the prose in these files; Swift resolves the declared composition and sends the resulting text.

## File format

Both files start with frontmatter delimited by standalone `---` lines. Use a JSON object inside those lines (a subset of YAML); Oko does not parse general YAML. The current schema is `1`.

`agent.md`:

```json
{
  "schema": 1,
  "presentation": { "voice": "voice.md" }
}
```

`voice.md`:

```json
{
  "schema": 1,
  "response": "replace"
}
```

The voice reference names the sibling bundled file exactly. Paths, URLs, and profile fragments are unsupported. The voice operation must be explicitly set to `replace` or `append`. The frontmatter and this README are never sent to the model.

The Response section of both files asks for a first line that is the answer itself. The app shows that line under the notch (see “Answer line” in [NOTCH_PANEL.md](../../docs/NOTCH_PANEL.md)), so keep that rule when rewording either section.

Section 3 of `agent.md` holds the `insert_here` contract: the fenced block the agent writes to have text put in the field the user called Oko on. Its syntax is read by the app (see [BLOCKS.md](../../docs/quick-composer-insert/BLOCKS.md)), so change the fence line, the action name or `replace=all` only together with the code. It is shared text, sent with every chat and not per input.

Below frontmatter, write ordinary Markdown. Start with plain identity prose, followed by any shared working rules in the agent file or voice identity and tone in the voice file. Each file must have one document-level heading spelled exactly `## Response`, as its last level-one or level-two section. Lower-level headings within Response are allowed. A heading shown inside a code fence or nested in a quote is not a section marker. Both the text before Response and the Response body must be nonempty. The formatter normalizes CRLF line endings and trims section edges; it preserves the Markdown inside each section.

An opening `You are {{app_name}}` uses the app bundle's display name. The formatter leaves the rest of the prompt untouched.

## Composition and delivery

| Model input | Exact order of source sections |
| --- | --- |
| Shared developer instructions | Agent text above Response, followed by the app's presentation handoff rule. |
| Written input | One Response heading, then the agent Response body. |
| Voice input with `replace` (current setting) | Voice identity and tone, one Response heading, then the voice Response body. The agent Response is omitted. |
| Voice input with `append` | Voice identity and tone, one Response heading, then the agent Response body, a blank line, and the voice Response body. |

The operation affects only Response for voice inputs. It never edits the shared agent instructions or grants permissions. Oko sends shared instructions when starting or resuming a chat. For each new input and each steering input, it selects the complete written or voice presentation using that input's mode. On the current Codex protocol, this presentation travels in a versioned ordinary text item; the shared handoff rule tells the model to use only the latest presentation for the current input. Switching back to written sends the complete agent Response again, with no voice identity or tone.

The app reads the bundled files once per process. Rebuild and relaunch to use source edits. Missing resources, malformed frontmatter, unsupported schema or operation, bad references, and malformed Response sections fail prompt loading. There is no silent fallback or partial prompt.

## Regression checks

`AgentInstructionTests` checks that the shared instructions carry the `insert_here` contract and the response sections do not. It checks exact rendered text for both operations, preserves Markdown and Unicode, rejects invalid documents, and compares the actual bundled prompts with the text in the input packets. The bundled-prompt test attaches the exact shared, written, and voice output to the Xcode result as `rendered-prompt-*`. `CodexClientTests` checks delivery on thread start and resume, new turns, and steering. Review these outputs when changing the formatter or the files.
