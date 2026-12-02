# Fast, cheap, progressively rendered LLM-generated UI: streaming, token cost and interactivity (as of 2 December 2026)

_Reading notes: every finding carries the source's date and a tag — **[spec]** normative text, **[measured]** a number someone ran, **[vendor claim]** a number or statement from the party selling the thing, **[third party]** a blog or reverse-engineering write-up, **[doc]** product documentation. Pages were read through a fetch tool that summarises; short quotes are as relayed by it, so re-check wording before quoting in print._

## 1. Time to first render: how do systems render partial output, and which format is easiest to render safely before it is complete?

### Takeaway
Three approaches are in use: (a) emit many small self-contained units, one per line, so every completed line is renderable (A2UI messages, json-render JSONL patches, OpenUI Lang statements); (b) emit one big JSON value and "heal" the incomplete prefix on every chunk (MCP Apps partial tool input, tool-argument streaming); (c) emit HTML and lean on the browser's tolerant incremental parser. Line-oriented flat formats are the easiest to render safely before completion, because the unit of validation is a finished line and nothing has to be guessed; HTML is the easiest to render at all, but safety then depends on a sanitizer or sandbox and on holding scripts until the end.

### Cited Findings

**Flat list with ids (adjacency list)**
- [spec, v1.0 last updated 8 Jun 2026] A2UI v1.0 is the "Current Specification"; components are a flat list linked by id references and may arrive in any order; exactly one must have id `root`, and components are buffered until it is defined; missing references should render placeholders; undefined bound data should be handled gracefully; the transport must deliver ordered, framed messages (JSONL, WebSocket frames or SSE given as examples). — [A2UI v1.0 spec](https://a2ui.org/specification/v1.0-a2ui/)
- [spec, v0.9.1, last updated 3 Dec 2025, status "Closed"] "The A2UI protocol defines the UI as a flat list of components. The tree structure is built implicitly using ID references"; "components may reference children or data bindings that do not yet exist"; until `root` exists "other component updates will have no visible effect, and they will be buffered." The page says new projects should target v1.0. — [A2UI v0.9.1 spec](https://a2ui.org/specification/v0.9.1-a2ui/)
- [vendor claim, 17 Apr 2026] The A2UI v0.9 Agent SDK adds "Resilient Streaming": "Incrementally parse and heal LLM output, allowing the client to render UI components as they are being generated", with no waiting for the full JSON block. No numbers given. — [Google Developers Blog](https://developers.googleblog.com/en/a2ui-v0-9-generative-ui/)
- [third party, 17 Apr 2026] Stated reason for v0.9's flatter JSON: "LLMs are trained on standard JSON and generate it natively"; v0.8's wrapper keys and typed arrays "were working against that"; under v0.8 structured output "LLMs kept breaking on complex nested structures at scale." — [CopilotKit blog](https://www.copilotkit.ai/blog/a2ui-whats-new-in-google-generative-ui-spec)

**JSON Lines patches**
- [doc, read 2 Dec 2026] json-render's SpecStream is "a JSONL-based streaming format where each line is a JSON patch operation that progressively builds your spec" (RFC 6902 `add/remove/replace/move/copy/test`, RFC 6901 paths such as `/root`, `/elements/card-1`). The compiled spec is `{ root, elements }` with elements keyed by id, each holding `type`, `props`, `children` (child ids). `compiler.push(chunk)` returns `{ result, newPatches }` and the UI updates when new patches exist. — [json-render streaming docs](https://json-render.dev/docs/streaming); [json-render repo](https://github.com/vercel-labs/json-render)

**Line-oriented DSL**
- [doc, read 2 Dec 2026] OpenUI Lang: one statement per line, `identifier = Expression`; positional arguments map to props "by Zod key order"; the entry statement is `root`; "Forward references allowed: a statement can use a name defined later"; when the stream ends the result "equals a parse of the full text." — [OpenUI Lang specification](https://www.openui.com/docs/openui-lang/specification)
- [vendor claim, talk submitted 25 Jun 2026] Thesys (maker of OpenUI) on why they left JSON after "10,000+ developers" used their first version: "JSON needs to be structurally complete before it can be parsed, while streaming UI needs to become useful before the full response is done"; partial or malformed JSON during streaming "often meant retries or broken renders." — [Fifth Elephant 2026 talk abstract](https://hasgeek.com/fifthelephant/fifthelephant-2026-call-for-submissions/sub/making-generative-ui-work-in-production-FDquBbKSYh65uVqDjeyZCe)

**One JSON value, healed while incomplete**
- [spec, stable 26 Jan 2026] MCP Apps: the host may repeatedly send `ui/notifications/tool-input-partial`; arguments are "best-effort recovery of incomplete JSON" (the host closes unclosed brackets and braces); views may ignore them and "MUST NOT rely on partial arguments for critical operations." The complete `tool-input` is sent at most once and precedes `tool-result`. — [MCP Apps specification 2026-01-26](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx)
- [doc, read 2 Dec 2026] Tool-based generative UI (CopilotKit pattern as documented by CrewAI): the model streams tool arguments token by token and the render function is re-invoked on every chunk; the guidance is to return an empty fragment until the needed fields exist and use null-safe access. — [CrewAI tool-based generative UI guide](https://docs.crewai.com/en/guides/frontend/tool-based-generative-ui)

**Streaming HTML**
- [doc, published 21 Jan 2025] Chrome's guidance: assigning accumulated output to `innerHTML` means "each time a new chunk is added, the entire set of previous chunks plus the new chunk need to be re-parsed as HTML"; prefer append-style APIs and a streaming parser that "processes incoming chunks individually and holds back the output until it's clear." — [Chrome: render streamed LLM responses](https://developer.chrome.com/docs/ai/render-llm-responses)
- [doc, published 19 May 2026, updated 8 Sep 2026] Chrome is adding element-level streaming HTML setters: `streamHTML`, `streamAppendHTML`, `streamReplaceWithHTML` and `…Unsafe` variants; usage is `response.body.pipeThrough(new TextDecoderStream()).pipeTo(el.streamHTMLUnsafe())`; safe variants sanitize by default, `runScripts` defaults to `false`; `streamHTMLUnsafe` "works more like the main parser" and defers `defer` scripts to stream end. Testable behind a flag from Chrome 148, "planned for launch in Chrome 155" (the page's support widget says 157 — the page contradicts itself). Firefox and Safari: not supported. `html-setters-polyfill` exists but "does not stream, and instead buffers and applies when complete." — [Chrome: declarative partial updates](https://developer.chrome.com/blog/declarative-partial-updates)
- [third party, tested 31 Oct 2026] With `streamAppendHTML`, a chunk cut mid-tag is held: "the parser holds on to it internally and reflects it in the DOM once the tag is complete"; "An incomplete tag is never displayed as a string." After aborting at `<p>one<ul><li>two` the DOM was `<p>one</p><ul><li>two</li></ul>` — no closing tags needed. Works unflagged "in Chrome 158 Beta and later"; "Safari and Firefox don't support it." — [azukiazusa.dev: stream-append-html](https://azukiazusa.dev/en/blog/stream-append-html)
- [third party, npm package v0.3.0, undated] A reverse-engineered rebuild of claude.ai's `show_widget` streams HTML from tool-call deltas: each delta is debounced 150 ms, then morphdom diffs the new HTML into the DOM ("new elements fade in smoothly, unchanged elements stay untouched", 0.3 s fade); "scripts run exactly once on the final chunk." This describes the rebuild, not Anthropic's own implementation. — [pi-generative-ui README](https://cdn.jsdelivr.net/npm/pi-generative-ui@0.3.0/README.md)
- [doc, read 2 Dec 2026] CopilotKit's OpenGenerativeUI `generateSandboxedUi` tool "streams custom HTML, CSS, and JavaScript into an isolated iframe" and fixes the parameter order `initialHeight → placeholderMessages → css → html → jsFunctions → jsExpressions`, i.e. size and placeholder first, style before markup, scripts last. — [CopilotKit/OpenGenerativeUI](https://github.com/CopilotKit/OpenGenerativeUI)

**Streaming Markdown with components**
- [doc, read 2 Dec 2026] Vercel's Streamdown pre-processes each partial string with `remend`, which detects and closes unterminated Markdown (bold/italic, links, lists); unclosed links/images get placeholder targets (`streamdown:incomplete-link`, `streamdown:incomplete-image`) that a custom component override can render as a loading state; code fences are deliberately left unclosed; `parseIncompleteMarkdown` defaults to true. — [Streamdown termination docs](https://streamdown.ai/docs/termination); [Vercel changelog](https://vercel.com/changelog/new-npm-package-for-automatic-recovery-of-broken-streaming-markdown)

### Inferences
- Ranking by "safe to render before complete": (1) line-delimited flat units (A2UI messages, JSONL patches, OpenUI Lang lines) — a finished line is a complete, validatable unit, and forward references are legal by design, so the client never guesses; (2) HTML through a streaming parser — the parser never shows a half tag and auto-closes open elements, but "safe" then means sanitizer or sandbox, and scripts must wait; (3) Markdown — needs a healing pass (remend) on every chunk; (4) one large nested JSON value — needs bracket-closing heuristics and the spec itself says not to trust the result.
- The "buffer until `root` arrives" rule means the model must emit the root early; a format that allows forward references only helps time-to-first-render if the prompt makes the model write top-down.
- Ordering inside the payload is itself a time-to-first-render lever (OpenGenerativeUI's size → placeholder → CSS → HTML → JS ordering; pi-generative-ui running scripts last).
- Outside Chromium, streaming HTML into an existing element still means either morphing a re-parsed full string (morphdom/idiomorph) or `document.write`-style tricks; the native streaming setters are Chromium-only as of late 2026.

### Gaps
- No source measured time-to-first-component across formats on the same model and prompt. The one benchmark that tracked time to first chunk removed it as "more misleading than useful" ([VGV, 23 Jul 2026](https://verygood.ventures/blog/benchmarking-llms-for-gen-ui.md)).
- How json-render buffers a JSON line split across chunks is not documented on the streaming page.
- WebKit (`WKWebView`) support for the streaming HTML setters: sources say Safari does not support them; no roadmap found.
- No source found on streaming MDX (compiled JSX) specifically; Streamdown's components are react-markdown-style overrides.
- Anthropic has not published how claude.ai streams `show_widget`; the only description is a third-party rebuild.

## 2. Design choices that cut output tokens

### Takeaway
The big levers, in rough order of effect, are: do not have the model write layout at all (pre-registered template, model emits data only); send data once and bind to it; let the client own styling; and use a compact surface syntax (positional arguments, no repeated keys). The only published format-level numbers are Thesys's own: 47–67% fewer tokens than JSON/YAML for the same UI, from a benchmark where the JSON was converted, not model-written.

### Cited Findings

**Compact syntax versus JSON (numbers)**
- [vendor benchmark, read 2 Dec 2026] OpenUI Lang vs three other formats over seven scenarios, tiktoken `gpt-5` encoder: totals YAML 9,122 / Vercel JSON-Render 10,180 / Thesys C1 JSON 9,948 / OpenUI Lang 4,800 tokens (−47.4% / −52.8% / −51.7%). Range: contact-form −67.1% vs JSON-Render (893 → 294), dashboard −45.4% (2,247 → 1,226), simple-table 340 → 148. — [OpenUI benchmarks README](https://raw.githubusercontent.com/thesysdev/openui/main/benchmarks/README.md)
- [methodology caveat, same source] "The LLM always generates OpenUI Lang, then the parsed AST is projected into the other three formats" — the JSON/YAML baselines were never written by a model; one generation per prompt with `gpt-5.2` at temperature 0; latency is "estimated decode latency at a fixed 60 tokens/second", not measured. — [OpenUI benchmarks README](https://raw.githubusercontent.com/thesysdev/openui/main/benchmarks/README.md)
- [vendor claim, read 2 Dec 2026] The OpenUI README's comparison table lists "Latency (60 tok/s)": OpenUI 4.9 s / 1x tokens; json-render 14.2 s / 3x; A2UI 14.2 s / 3x; CopilotKit OpenGenUI ~20 s / 4x. A2UI and OpenGenUI are not in the published benchmark. — [OpenUI README](https://raw.githubusercontent.com/thesysdev/openui/main/README.md)
- [vendor claim, Jun 2026] Thesys talk abstract: "50 to 67% fewer tokens" and "2 to 3x faster render latency" after moving from JSON to a line-oriented language. — [Fifth Elephant 2026 abstract](https://hasgeek.com/fifthelephant/fifthelephant-2026-call-for-submissions/sub/making-generative-ui-work-in-production-FDquBbKSYh65uVqDjeyZCe)
- [third party, 15 May 2026] An independent write-up repeats the totals, notes the 60 tok/s figure is "helpful for intuition" only, and recommends re-running on your own component library. — [mer.vin](https://mer.vin/2026/05/openui-lang-mit-generative-ui-that-cuts-llm-output-tokens-versus-json/)

**Measured size of a closed-catalog response**
- [measured, updated 3 Sep 2026] In Very Good Ventures' A2UI benchmark (33 model configurations, 3 turns × 5 iterations each), average output per turn was 368–667 tokens (reasoning tokens included for thinking models), with average round trip from 1,656 ms (gemini-3.5-flash-lite, thinking off) to 17,056 ms (kimi-k2.7-code). — [VGV GenUI benchmarks](https://verygood.ventures/resources/genui-benchmarks/)

**Template + data (model writes no layout)**
- [spec, 26 Jan 2026] MCP Apps UIs are predeclared `ui://` resources (`text/html;profile=mcp-app`) linked from a tool via `_meta.ui.resourceUri`; the model's only output is the tool call. Stated reasons: hosts can "prefetch templates before tool execution, improving performance", separating template from data "improves caching", and templates can be reviewed at connection time. — [MCP Apps specification](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx)
- [doc, read 2 Dec 2026] ChatKit widgets are authored as templates in ChatKit Studio and loaded from a `.widget` file; Jinja-style `{{ }}` placeholders are rendered with runtime data before the widget is streamed; the data shape comes from the template's `jsonSchema`. — [ChatKit Python: widgets](https://openai.github.io/chatkit-python/concepts/widgets)
- [doc, dated 2020, page updated 18 Dec 2025] Adaptive Cards Templating "enables the separation of data from the layout"; "It makes transmissions over the wire smaller… if you use the same template multiple times, or want to update it with new data, you just need to send new data to the device"; syntax `${name}`, `"$data": "${peers}"` to repeat over an array. No size numbers. — [Adaptive Cards templating overview](https://learn.microsoft.com/en-us/adaptive-cards/templating/)

**Send data once and bind to it**
- [spec, Jun 2026] A2UI: bindings are JSON Pointers into a per-surface data model; a container's `children` can be a template (`componentId` + `path`) that stamps one child per array item, with relative paths inside the item scope; v1.0 allows the initial component tree and data model inside `createSurface`. — [A2UI v1.0 spec](https://a2ui.org/specification/v1.0-a2ui/)
- [doc, read 2 Dec 2026] json-render: "Every spec can include a `state` object that holds the data your UI reads from"; props read it with `{"$state": "/path"}`; `repeat` "renders its children once per item in a state array"; `$template` interpolates `${/path}`. — [json-render data binding](https://json-render.dev/docs/data-binding)

**Client owns layout and styling**
- [spec, Jun 2026] A2UI v1.0 "removes theme properties": a `createSurface` that includes `theme` is invalid. — [A2UI v1.0 spec](https://a2ui.org/specification/v1.0-a2ui/)
- [third party, 17 Apr 2026] A2UI's framing: the agent "just describes intent while the client owns rendering." — [CopilotKit blog](https://www.copilotkit.ai/blog/a2ui-whats-new-in-google-generative-ui-spec)

**Free code is the expensive end**
- [vendor statement, Nov 2025 research blog] Google's Generative UI (model writes full HTML/CSS/JS, Gemini 3 Pro): the implementation "can sometimes take a minute or more to generate results"; the human-preference evaluation "did not take into account generation speed." — [Google Research blog](https://research.google/blog/generative-ui-a-rich-custom-visual-interactive-user-experience-for-any-prompt/)

### Inferences
- The OpenUI README's "4.9 s vs 14.2 s, 3x" row matches only the contact-form scenario (294 tokens ÷ 60 ≈ 4.9 s; 849 ÷ 60 ≈ 14.2 s, which is the C1 JSON figure). Across all seven scenarios the benchmark's own ratio is about 2.1x, not 3x. Treat "3x" as a best case.
- Because the JSON baselines were projected from an AST rather than written by a model, the benchmark measures syntax overhead only. It says nothing about whether a model would write shorter or longer UIs in each format, or about error rates.
- Order of magnitude from the measured data: a closed-catalog card or small form is roughly 400–650 output tokens and 1.7–8 s on mainstream models; free HTML/JS pages are an order of magnitude more tokens and can reach a minute. Template + data cuts the first figure further because only the data is generated.
- Positional arguments (OpenUI Lang) are the extreme form of "short attribute names": keys vanish entirely, at the cost of the model having to remember argument order from the prompt.

### Gaps
- No published number isolates the saving from short attribute names, from client-owned styling, or from data binding versus inlined data.
- No independent replication of the OpenUI token benchmark with model-written JSON baselines was found.
- No head-to-head of HTML versus JSON-catalog output tokens for the same UI was found; the HTML-is-slower evidence is Google's "a minute or more" statement only.
- The A2UI v1.0 `@`-prefixed keys (`@path`, `@call`) change token counts relative to v0.9 by an unknown amount.

## 3. Updating a shown UI: resend versus patch

### Takeaway
Declarative systems update by id or by path and keep data updates separate from structure updates; none of the specs resend the whole tree for a value change. HTML-based systems either append only, morph a re-parsed full string, or re-render from fresh tool data inside the iframe; model-written HTML generally has no patch path at all.

### Cited Findings
- [spec, Jun 2026] A2UI: `updateComponents` adds or updates components in a surface (stored in a map by id); `updateDataModel` has upsert semantics at a JSON Pointer path — it "replaces the value at the specified path", and a null/omitted value removes the key. JSON Patch is not used. v1.0 adds `callRendererFunction` / `callAgentFunction` RPC messages. — [A2UI v1.0 spec](https://a2ui.org/specification/v1.0-a2ui/); [A2UI v0.9.1 spec](https://a2ui.org/specification/v0.9.1-a2ui/)
- [doc, read 2 Dec 2026] A2UI docs: "Sending a component with an existing ID updates that component." — [A2UI concepts: components](https://a2ui.org/concepts/components/)
- [doc, read 2 Dec 2026] AG-UI state: `STATE_SNAPSHOT` "delivers a complete representation of an agent's current state" (replace entirely); `STATE_DELTA` "delivers incremental updates to the state using JSON Patch format (RFC 6902)". Snapshots at the start and after interruptions; deltas for "frequent small updates" and "large state objects where most properties remain unchanged." "If inconsistencies are detected after applying patches, the frontend can request a fresh `STATE_SNAPSHOT`." The sample implementation only logs a warning on a failed patch. No bandwidth numbers. — [AG-UI state docs](https://docs.ag-ui.com/concepts/state)
- [doc, read 2 Dec 2026] json-render uses the same JSONL RFC 6902 stream to build a spec; elements are addressed as `/elements/<id>`, so a later `replace` on one element or prop is a patch. — [json-render streaming docs](https://json-render.dev/docs/streaming)
- [spec, 26 Jan 2026] MCP Apps has no UI patch message. The view re-renders itself from `tool-result`, can call server tools via `tools/call` for fresh data, and can push `ui/update-model-context`, where "Each request overwrites the previous context sent by the View." — [MCP Apps specification](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx)
- [doc, 2021, updated 2023] Adaptive Cards: an `Action.Execute` response of type `application/vnd.microsoft.card.adaptive` carries a whole card "that the client should display in place of the current one" — full replace. — [Adaptive Cards universal action model](https://learn.microsoft.com/en-us/adaptive-cards/authoring-cards/universal-action-model)
- [doc, read 2 Dec 2026] CopilotKit OpenGenerativeUI (model-written HTML/JS): prior outputs stay as separate artifacts and there is "no cross-call patch API." — [CopilotKit/OpenGenerativeUI](https://github.com/CopilotKit/OpenGenerativeUI)
- [doc, read 2 Dec 2026] idiomorph matches old and new nodes by "a set of all ids found within that element" (own id plus descendants'); non-empty intersection means a match, so id-less parents match through their children; morphing in place "preserves the node in the DOM, and allows state (such as focus) to be retained"; options include `ignoreActiveValue` and `restoreFocus`; "approximately equal to 10% slower than morphdom for large DOM morphs." CDN example shows v0.8.0. — [idiomorph README](https://github.com/bigskysoftware/idiomorph)
- [doc, May–Sep 2026] Chrome's out-of-order patching: `<template for>` replaces content at named processing-instruction placeholders (`<?marker>`, `<?start>`/`<?end>`), restricted to the same parent element; Chrome/Edge 150, not Firefox or Safari. — [Chrome: declarative partial updates](https://developer.chrome.com/blog/declarative-partial-updates)

**What breaks**
- [third party, Oct 2026] Re-setting full HTML on each chunk: "elements are recreated on every update"; an opened `<details>` closes on the next chunk; text selections are lost and CSS animations restart; reparsing "grows as the response gets longer." Append-only streaming keeps `<details>` open. — [azukiazusa.dev](https://azukiazusa.dev/en/blog/stream-append-html)
- [doc] idiomorph still has to detach a node when siblings change order. — [idiomorph README](https://github.com/bigskysoftware/idiomorph)
- [community report, read 2 Dec 2026] A self-hosted ChatKit backend thread reports widgets vanishing after reload and buttons failing mid-turn; unverified single report. — [OpenAI community forum](https://community.openai.com/t/chatkit-widget-persistence-button-reliability-broken-on-self-hosted-backend/1369590)

### Inferences
- Separating "structure" from "data" (A2UI's two update messages, json-render's `state`, MCP Apps' template vs `structuredContent`) is what makes cheap updates possible: a value change costs a path and a value, not a re-emitted layout.
- JSON Patch needs both sides to agree on the prior document; AG-UI's answer is "resync with a snapshot", and its own sample code shows the failure is easy to swallow silently. A2UI sidesteps this by using idempotent upserts by id/path rather than positional patch ops.
- Morphing only preserves state reliably where the model emits stable ids; idiomorph's id-set matching reduces, but does not remove, that dependency.

### Gaps
- json-render's edit modes (patch / merge / diff) for changing an existing spec are mentioned in package listings but were not readable in the docs fetched.
- No measurements of token or latency savings from patching versus resending in any of these systems.
- How claude.ai or ChatGPT handle "change this widget" (regenerate vs patch) is not documented in sources found.

## 4. Interactivity classes and their cost; sandboxing model-written code

### Takeaway
All mature systems expose the same three tiers and push as much as possible into the first: local state the renderer owns (free, instant), an explicit event back to the server or agent (a network or model round trip), and model-written script (only inside an isolated frame). The declarative specs make tier 1 the default — inputs write to a local data model and nothing is sent until an action fires. No source publishes the startup cost of the iframe sandbox.

### Cited Findings

**Tier 1 — local, no model call**
- [spec, Jun 2026] A2UI: input components update the local data model immediately, "local to the renderer"; nothing goes to the agent until a user action fires. `action.functionCall` runs a registered local function (e.g. `openUrl`); `action.event` sends `name`, optional `userMessage` and `context` to the agent, and `sendDataModel` attaches the full model. — [A2UI v1.0 spec](https://a2ui.org/specification/v1.0-a2ui/)
- [doc, read 2 Dec 2026] OpenUI Lang: `$variables` hold local state; `@Set($var, value)` evaluates when the action runs; `@Reset(...)` restores defaults. — [OpenUI Lang specification](https://www.openui.com/docs/openui-lang/specification)
- [doc, read 2 Dec 2026] json-render: form components use `{"$bindState": "/path"}` "for two-way binding"; `$cond/$then/$else` chooses prop values from state. — [json-render data binding](https://json-render.dev/docs/data-binding)

**Tier 2 — event or intent back to server/agent**
- [spec, 26 Jan 2026] MCP Apps splits tier 2 in two: the view can call server tools directly (`tools/call`) with no model turn, and tools marked `visibility: ["app"]` are hidden from the model's tool list; or it can add a conversation message (`ui/message`, host may ask consent) or update model context (`ui/update-model-context`, which hosts may defer to the next user message). — [MCP Apps specification](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx)
- [doc, read 2 Dec 2026] OpenAI Apps SDK: `callTool(name, args)` invokes an MCP tool from the widget; `sendFollowUpMessage({prompt})` posts a message as the component; `setWidgetState(state)` "Stores a new snapshot synchronously; call it after every meaningful UI interaction." New UI should use the MCP Apps bridge; `window.openai` is described as the legacy API. — [Apps SDK reference](https://developers.openai.com/apps-sdk/reference)
- [doc, read 2 Dec 2026] OpenUI Lang: `@ToAssistant(message, context?)` sends a `continue_conversation` event; `@Run(ref)` runs a declared Query/Mutation; `@OpenUrl(url)`. — [OpenUI Lang specification](https://www.openui.com/docs/openui-lang/specification)
- [doc, read 2 Dec 2026] CopilotKit OpenGenerativeUI: a user-clicked follow-up "can send selected values through the validated host bridge and start another agent turn"; local controls run inside the sandbox. — [CopilotKit/OpenGenerativeUI](https://github.com/CopilotKit/OpenGenerativeUI)

**Tier 3 — model-written or app-written script, sandboxed**
- [spec, 26 Jan 2026] MCP Apps web hosts must use a double iframe: "the Host MUST wrap the View and communicate with it through an intermediate Sandbox proxy" on a different origin; the proxy loads the HTML only after `ui/notifications/sandbox-resource-ready`. CSP is deny-by-default (`default-src 'none'`, `connect-src 'none'`) and opened only by declared `connectDomains`, `resourceDomains`, `frameDomains`; hosts "MAY further restrict but MUST NOT allow undeclared domains." The host must not send anything to the view before `ui/notifications/initialized`. Hosts "MAY prefetch and cache UI resource content." — [MCP Apps specification](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx)
- [third party, v0.3.0, undated] The claude.ai `show_widget` rebuild runs model-written scripts only once, on the final chunk, and loads chart libraries from a CDN; in that rebuild widgets are display-only ("there's no return channel for clicks or input"). Its host library claims to open a `WKWebView` window "in under 50ms" (vendor claim, unmeasured here). — [pi-generative-ui README](https://cdn.jsdelivr.net/npm/pi-generative-ui@0.3.0/README.md)
- [doc, Sep 2026 / third party, Oct 2026] Without an iframe, Chrome's safe streaming setters strip scripts: `runScripts` defaults to false, and even an allow-listed `<script>` is removed by the sanitizer; an allowed `<img src>` still makes a network request, so CSP `img-src` is still needed. — [Chrome: declarative partial updates](https://developer.chrome.com/blog/declarative-partial-updates); [azukiazusa.dev](https://azukiazusa.dev/en/blog/stream-append-html)
- [third party, 17 Apr 2026] A2UI's position on tier 3: agents "reference named functions already registered on the client"; "Nothing executable crosses the boundary." — [CopilotKit blog](https://www.copilotkit.ai/blog/a2ui-whats-new-in-google-generative-ui-spec)

**How they decide**
- [third party, 27 Apr 2026] One practitioner's rule: the closer a system gets to the model emitting arbitrary code at runtime, the harder it is to test and to recover from failures; high-risk actions should be confirmed outside the generated UI, and a deterministic policy should reject incompatible component–action pairs at render time. Asserted, not measured. — [tianpan.co](https://tianpan.co/blog/2026-04-27-generative-ui-production-discipline)

### Inferences
- The decision rule that falls out of the specs: if the behaviour only changes what is visible or what a local value is, keep it in the renderer (tier 1); if it needs fresh server data but no reasoning, call a tool directly without a model turn (MCP Apps app-only tools — "tier 2a"); only when the next step needs the model's judgment, send a message or event ("tier 2b"). Tier 3 is reserved for visuals that no catalog covers.
- Script-at-end is the common compromise for model-written code: markup and CSS stream and paint progressively, interactivity arrives when the tool call completes. Time-to-first-paint stays short; time-to-interactive equals full generation time.
- MCP Apps' "prefetch and cache the template" plus "wait for initialized before sending data" implies the sandbox handshake is a known startup cost that hosts are expected to hide by warming the frame early.

### Gaps
- No measured numbers found for iframe/sandbox-proxy startup, the `ui/initialize` handshake, or cross-process `postMessage` overhead in MCP Apps or the Apps SDK. A general search found only architectural notes (sandboxed iframes may be placed in a separate renderer process; an unconfirmed benchmark hypothesis for Chrome ≥127).
- Shadow DOM and isolated worlds as isolation for generated UI: no generative-UI source found that relies on either; every system reviewed uses an iframe, a sanitizer, or no code at all.
- Adaptive Cards' client-only actions (`Action.ToggleVisibility`, `Action.ShowCard`) were not confirmed in the pages fetched.

## 5. Declarative local behaviour without scripts

### Takeaway
A lot is possible with zero model-written JavaScript: two-way input binding, conditional props and visibility, list templating, string/number/date formatting, validation that disables a button, opening URLs, and local variable sets — all as named, pre-registered client functions or binding expressions. On the HTML side, popovers and dialogs can now be opened declaratively. What is missing everywhere is arbitrary computation (e.g. a slider recalculating a derived chart) unless the host registers a function for it.

### Cited Findings
- [spec, Jun 2026] A2UI basic catalog functions (renderer-side): `@index`, `required`, `regex`, `length`, `numeric`, `email`, `formatString`, `formatNumber`, `formatCurrency`, `formatDate`, `pluralize`, `openUrl`, `and`, `or`, `not`. Input components can declare `checks`; on buttons, "If any check fails, the button is automatically disabled." `formatString` interpolates `${...}` expressions with nested calls. — [A2UI v1.0 spec](https://a2ui.org/specification/v1.0-a2ui/); [A2UI v0.9.1 spec](https://a2ui.org/specification/v0.9.1-a2ui/)
- [vendor, 17 Apr 2026] A2UI v0.9 added client-defined functions ("perfect for validation") and client-to-server data syncing. — [Google Developers Blog](https://developers.googleblog.com/en/a2ui-v0-9-generative-ui/)
- [doc, read 2 Dec 2026] json-render expressions: `$state`, `$item`, `$index`, `$cond/$then/$else`, `$template`, `$computed`, `$bindState`, `$bindItem`, plus `repeat`; a separate directives package adds `$format`, `$math`, `$concat`, `$count`, `$truncate`, `$pluralize`, `$join`, `$t`. The repo describes the result as "no arbitrary code execution." — [json-render data binding](https://json-render.dev/docs/data-binding); [json-render repo](https://github.com/vercel-labs/json-render)
- [doc, read 2 Dec 2026] OpenUI Lang: `$variables`, `@Set`, `@Reset`, declared `Query`/`Mutation` statements, and `@`-prefixed built-in functions. — [OpenUI Lang specification](https://www.openui.com/docs/openui-lang/specification)
- [doc, updated Dec 2025] Adaptive Cards templating binds `${...}` expressions and repeats with `$data`, expanded "on the back-end or directly on the client." — [Adaptive Cards templating overview](https://learn.microsoft.com/en-us/adaptive-cards/templating/)
- [doc, read 2 Dec 2026] HTML invoker commands: `<button commandfor="id" command="toggle-popover|hide-popover|show-modal|close">` controls popovers and dialogs with no script; "Baseline 2025 / Newly available. Since December 2025, this feature works across the latest devices and browser versions." Custom commands (`--name`) need a JS `command` listener. — [MDN: Invoker Commands API](https://developer.mozilla.org/en-US/docs/Web/API/Invoker_Commands_API)
- [third party, Oct 2026] `<details>` works as a script-free reveal in streamed HTML and stays open under append-only streaming, but the default Sanitizer removes `<details>`, `<summary>`, `<img>`, `<style>`, `<form>` and strips `class`, `id`, `style` — they must be explicitly allow-listed. — [azukiazusa.dev](https://azukiazusa.dev/en/blog/stream-append-html)

### Inferences
- Mapping the brief's examples to zero-script mechanisms: toggle/reveal → `<details>`, popover/invoker commands, or a bound boolean with a visibility condition; tabs → a bound "selected" value plus conditional visibility (catalog Tabs component); sort/filter → only if the catalog exposes a function or a component that sorts internally; slider recalculation → `formatString`/`$math`/`$computed` over a bound value for simple arithmetic, otherwise a host-registered function. Nothing in the specs lets the model define a new function inline.
- The practical boundary is "named function registered by the client": expressiveness grows by adding functions to the catalog, which also grows the prompt (see question 6).
- The default browser sanitizer is hostile to the very elements that give script-free interactivity (`details`, `id` for `commandfor`), so an HTML-without-scripts design needs a custom allow-list.

### Gaps
- CSS-only state techniques (`:has(:checked)`, radio/checkbox hacks) for generated UI: no source found discussing their use or reliability with model output.
- Whether json-render's `$computed` and `watch` can express derived values without host code was not readable in the docs fetched.
- No source compares how often models correctly use binding expressions versus inlining values.

## 6. Prompt-side cost

### Takeaway
Catalog systems generate the system prompt from the component library, and since A2UI v0.9 the full schema plus examples lives in the prompt rather than in a structured-output constraint. Almost nobody publishes the size. The one concrete data point is a reverse-engineering of claude.ai's widget guidelines: about 72 KB in total, split into five modules of 17–59 KB that the model loads on demand through a `read_me` call. Template-based systems (MCP Apps, ChatKit) put almost nothing in the prompt beyond a tool description.

### Cited Findings
- [spec, Dec 2025 / Jun 2026] A2UI v0.9 "is designed to be embedded directly within a model's prompt", where v0.8 "was optimized for LLMs that support structured output"; the prompt should include "The A2UI JSON schema, including the component catalog"; the trade-off is that it "requires more complex post-generation validation, as the LLM is not strictly constrained by the schema." — [A2UI v0.9.1 spec](https://a2ui.org/specification/v0.9.1-a2ui/)
- [doc, read 2 Dec 2026] AG2's A2UI integration exposes `include_schema_in_prompt` (the full JSON schema: better validation, more tokens) and `include_rules_in_prompt`, both default true, to trade strictness for a shorter prompt. — [AG2 A2UI capabilities](https://docs.ag2.ai/docs/user-guide/a2ui/capabilities/)
- [vendor, 17 Apr 2026] A2UI v0.9 SDK supports "Dynamic Catalogs" switchable at runtime and adds unspecified "caching layers" aimed at "a high-performance, low-latency UI experience." — [Google Developers Blog](https://developers.googleblog.com/en/a2ui-v0-9-generative-ui/)
- [doc, read 2 Dec 2026] json-render: `catalog.prompt()` "returns a system prompt describing your components, prop schemas, actions, and the spec format." — [json-render repo](https://github.com/vercel-labs/json-render)
- [doc, read 2 Dec 2026] OpenUI: "Generate prompt instructions from that component library"; a CLI emits system prompts or JSON schema from a library definition. — [OpenUI README](https://raw.githubusercontent.com/thesysdev/openui/main/README.md)
- [third party, v0.3.0, undated] Extracted claude.ai `show_widget` guidelines: modules `interactive` 19 KB, `chart` 22 KB, `mockup` 19 KB, `art` 17 KB, `diagram` 59 KB; "72K" total after de-duplication; loaded "lazy, only the relevant modules" via a `read_me` tool call; verification against the live system "4/5 exact, 1 has a single whitespace char difference." — [pi-generative-ui README](https://cdn.jsdelivr.net/npm/pi-generative-ui@0.3.0/README.md)
- [spec, 26 Jan 2026] MCP Apps: `structuredContent` is "not added to model context" and `_meta` is not meant for the model; `content` is the text for the model. — [MCP Apps specification](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx); contradicted in practice by the [OpenAI Apps SDK reference](https://developers.openai.com/apps-sdk/reference), which says only `structuredContent` and `content` appear in the transcript and to keep `structuredContent` lean because the model reads it as-is, with `_meta` the widget-only channel.
- [third party, 27 Apr 2026] "Production catalogs converge on 20–40 primitives plus a handful of composed patterns"; a 200-component design system "is too wide." Asserted without data. — [tianpan.co](https://tianpan.co/blog/2026-04-27-generative-ui-production-discipline)
- [measured, Jul 2026] In the VGV benchmark, input was "nearly identical across tests", so only output tokens were tracked — the catalog prompt is a fixed cost per request. — [VGV blog](https://verygood.ventures/blog/benchmarking-llms-for-gen-ui.md)

### Inferences
- At roughly 4 characters per token, the claude.ai modules are about 4–15k tokens each and ~18k in total: too big to carry on every turn, which is why they sit behind an on-demand tool call. The cost is one extra tool round trip before the first widget in a conversation.
- A static, generated catalog prompt is a stable prefix and therefore a natural fit for provider prompt caching; switching catalogs at runtime ("dynamic catalogs") or injecting per-turn examples ahead of the catalog would break that prefix. No source reviewed states this explicitly.
- Two ways to keep prompt cost down are visible: a small closed catalog always in the prompt (A2UI basic catalog, 20–40 primitives), or large free-form guidance loaded lazily by topic (claude.ai). They trade a fixed per-turn input cost against an extra round trip.

### Gaps
- No token counts published for the A2UI basic catalog schema + rules, a typical `catalog.prompt()`, or an OpenUI generated prompt.
- No generative-UI source documents its use of provider prompt caching (hit rates, savings, breakpoint placement).
- Whether hosts add `structuredContent` to model context is host-dependent; the MCP Apps spec and OpenAI's reference disagree as quoted above.

## 7. Small and fast models

### Takeaway
With a closed catalog and a prompt-embedded schema, small models are now reliable: in the only independent benchmark found, every listed configuration — including flash-lite, mini and Haiku-class models with thinking off — shows 0.0% structural errors, and the smallest models are the fastest at about 1.7–3.4 s per turn. The evidence for small models writing free-form UI code is weak or negative.

### Cited Findings
- [measured, page updated 3 Sep 2026; page metadata says modified 18 Nov 2026] VGV A2UI benchmark, average round trip per turn / average output tokens: gemini-3.5-flash-lite (thinking off) 1,656 ms / 453; gemini-3.1-flash-lite 1,915 ms / 480; gpt-5.4-mini 3,089 ms / 368 (thinking on) and 3,370 ms / 472 (off); claude-haiku-4-5 5,279 ms / 519; claude-sonnet-5 5,665 ms / 562; gpt-5.5 7,976 ms / 609; claude-opus-4-8 7,818 ms / 616; kimi-k2.7-code 17,056 ms / 667. "Structural hallucinations" (invented catalog items or props, schema/spec failures, errored or unrenderable turns): 0.0% for all 33 configurations. 3 turns × 5 iterations each; the catalog uses no tools. — [VGV GenUI benchmarks](https://verygood.ventures/resources/genui-benchmarks/)
- [measured, 23 Jul 2026] Earlier runs did see failures: "one Gemini model sent its component list as a bare array, instead of valid A2UI, on 6 of 15 turns"; also sliders without value/min/max, a radio card without options, and components outside the catalog. Turning thinking off is "Often, yes" faster. Advice: "Try the fastest models first"; use slower, higher-thinking models for tool calls, agent flows or complex dashboards. — [VGV blog](https://verygood.ventures/blog/benchmarking-llms-for-gen-ui.md)
- [vendor claim, read 2 Dec 2026] Thesys's OUI-1, a 4B-active-parameter model fine-tuned for OpenUI Lang, scored 71.7% on Thesys's own Generative UI Benchmark versus 13.0% for its base model, and produced 55 valid outputs of 60 on a held-out component library versus 23. — [Webkul blog on OUI-1](https://webkul.com/blog/oui-1-the-generative-ui-model/)
- [anecdote, read 2 Dec 2026] One developer running Gemma 4 locally on OpenUI output: the smallest variant showed "Structural breakdown in longer outputs… You get a valid shell with broken inner components"; larger variants made semantic errors such as wrong component names. — [dev.to](https://dev.to/shogun444/gemma-4-on-16gb-ram-what-actually-works-for-structured-ai-workflows-3kmb)
- [doc, read 2 Dec 2026] json-render's own streaming example uses `anthropic/claude-haiku-4.5` with `system: catalog.prompt()`. — [json-render streaming docs](https://json-render.dev/docs/streaming)
- [vendor statement, Nov 2025] The free-code end of the spectrum was built on Gemini 3 Pro and can take "a minute or more." — [Google Research blog](https://research.google/blog/generative-ui-a-rich-custom-visual-interactive-user-experience-for-any-prompt/)

### Inferences
- For closed-catalog output of ~500 tokens, model choice moves latency by about 5x (1.7 s to 8 s among mainstream models) while structural validity is flat, so the cheapest fast model is the rational default and reasoning effort is the first thing to turn down. Layout quality is not captured by these numbers.
- The benchmark's thinking-on rows are not uniformly slower (gpt-5.4-mini was faster with thinking on), so "low effort is faster" should be measured per model rather than assumed.
- The 0.0% column and the July failure reports are consistent if prompts or models were fixed between July and September; the page does not say which.

### Gaps
- The VGV page does not state the A2UI version or catalog used, gives no variance, and its failure-rate column is uniformly 0.0% despite a caption implying otherwise.
- A local-model A2UI benchmark report (seven local models, May 2026) exists as a PDF but could not be read with the tools available ([a2ui-bench report](https://a2ui-bench.web.app/reports/M1Max-a2ui.pdf)).
- No vendor guidance was found that names which UI formats suit low reasoning effort; no benchmark of small models writing HTML/JS widgets versus catalog JSON.
- No independent small-model results for OpenUI Lang or JSONL patches.

## 8. Reported failure modes in production and their mitigations

### Takeaway
The recurring failures are: structurally broken output mid-stream, wrong envelope shape, invented components or missing required props, visual instability while streaming (flicker, lost state, scroll jumps), and "quiet" failures that validate but are wrong. The standard mitigations are a closed catalog with schema validation on every output, drop-or-default for bad nodes, a validation error fed back to the model, append or morph rather than rebuild, per-frame batching, and scripts held until the end.

### Cited Findings

**Broken or partial structure**
- [vendor claim, Jun 2026] With JSON at scale, partial or malformed JSON during streaming "often meant retries or broken renders"; outputs were "token-heavy" and "latency grew with response size." — [Fifth Elephant 2026 abstract](https://hasgeek.com/fifthelephant/fifthelephant-2026-call-for-submissions/sub/making-generative-ui-work-in-production-FDquBbKSYh65uVqDjeyZCe)
- [third party, 17 Apr 2026] Under structured output, "LLMs kept breaking on complex nested structures at scale" — the reason A2UI moved to prompt-embedded schema plus validation. — [CopilotKit blog](https://www.copilotkit.ai/blog/a2ui-whats-new-in-google-generative-ui-spec)
- [measured, Jul 2026] Wrong envelope: a bare array instead of valid A2UI on 6 of 15 turns for one model. — [VGV blog](https://verygood.ventures/blog/benchmarking-llms-for-gen-ui.md)
- Mitigations: heal incomplete JSON by closing brackets but treat it as untrusted ([MCP Apps spec](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx)); incremental parse-and-heal in the SDK ([Google Developers Blog](https://developers.googleblog.com/en/a2ui-v0-9-generative-ui/)); line-oriented formats where each unit is complete ([OpenUI Lang spec](https://www.openui.com/docs/openui-lang/specification)); for HTML, the streaming parser auto-closes and never shows half tags ([azukiazusa.dev](https://azukiazusa.dev/en/blog/stream-append-html)); for Markdown, close unterminated syntax before parsing ([Streamdown docs](https://streamdown.ai/docs/termination)).

**Hallucinated components and props**
- [measured, Jul 2026] Observed: components not in the catalog; a slider with no value/min/max; a radio card with no options. — [VGV blog](https://verygood.ventures/blog/benchmarking-llms-for-gen-ui.md)
- [doc, read 2 Dec 2026] OpenUI Lang's parser rules: `unknown-component` → dropped; `missing-required` and `type-mismatch` → "Default if any, else dropped"; `excess-args` → "Extras dropped, still renders"; an invalid custom action "is a no-op." — [OpenUI Lang specification](https://www.openui.com/docs/openui-lang/specification)
- [spec, Jun 2026] A2UI's prompt–generate–validate loop returns a standard error to the model (`code`: `VALIDATION_FAILED`, `UNALLOWED_PARENT` or `UNALLOWED_CHILD`, plus `surfaceId`, `path`, `message`) so it can self-correct; clients skip invalid references. — [A2UI v1.0 spec](https://a2ui.org/specification/v1.0-a2ui/)
- [third party, Apr 2026] Wide catalogs make the model pick poor components or invent props; keep to 20–40 primitives; "The validator runs on every output, not just in CI." Asserted. — [tianpan.co](https://tianpan.co/blog/2026-04-27-generative-ui-production-discipline)
- [doc, read 2 Dec 2026] For tool-named components, a name mismatch between backend tool and frontend renderer silently breaks routing; LangChain's guidance is a collapsible raw-JSON fallback for unknown tool names. — [CrewAI guide](https://docs.crewai.com/en/guides/frontend/tool-based-generative-ui); [LangChain frontend tool calling](https://docs.langchain.com/oss/javascript/langchain/frontend/tool-calling)

**Quiet failures**
- [third party, Apr 2026] "The dangerous failures are quiet": a form asking for a card after payment, a hard-coded `direction: ltr`, a "Save changes" button wired to a delete action — all pass schema validation. Proposed defences: confirmation outside generated UI for high-risk actions, render-time policy on component–action pairs, evals on correctness, design-system adherence, layout integrity and handler routing. — [tianpan.co](https://tianpan.co/blog/2026-04-27-generative-ui-production-discipline)
- [vendor blog, read 2 Dec 2026] A fabricated value inside a widget is more dangerous than in chat text because "the widget looks trustworthy." — [VGV: hallucinations in generative UI](https://verygood.ventures/blog/generative-ui-hallucinations-four-layer-defense/)

**Layout thrash, flicker, lost state while streaming**
- [third party, 1 May 2026] Rebuilding the DOM on every tick destroys and re-adds nodes "up to 80 times per second at fast speeds"; flicker is visible around a 30 ms stream interval and disappears once the rebuild is replaced by appending to a live text node. Fixes: buffer incoming text and flush once per `requestAnimationFrame`; auto-scroll only if the user is within 60 px of the bottom; render immediately and stop cursor animation under `prefers-reduced-motion`; `role="log"` with `aria-live="polite"`. — [Smashing Magazine](https://smashingmagazine.com/2026/05/designing-stable-interfaces-streaming-content/)
- [third party, Oct 2026] Full re-set per chunk closes open `<details>`, drops text selection and restarts CSS animations. — [azukiazusa.dev](https://azukiazusa.dev/en/blog/stream-append-html)
- [third party, undated] Debounce (150 ms) plus DOM morphing so unchanged elements are untouched and new ones fade in. — [pi-generative-ui README](https://cdn.jsdelivr.net/npm/pi-generative-ui@0.3.0/README.md)
- [doc, read 2 Dec 2026] OpenGenerativeUI sends `initialHeight` and `placeholderMessages` before any markup. — [CopilotKit/OpenGenerativeUI](https://github.com/CopilotKit/OpenGenerativeUI)
- [spec, 26 Jan 2026] MCP Apps views report `ui/notifications/size-changed`, debounced and only when dimensions actually change. — [MCP Apps specification](https://raw.githubusercontent.com/modelcontextprotocol/ext-apps/main/specification/2026-01-26/apps.mdx)

**Security of streamed output**
- [doc, Jan 2025] Sanitize the accumulated output, not single chunks ("dangerous code could be split over different chunks"), and stop rendering if the sanitizer removes anything. — [Chrome: render streamed LLM responses](https://developer.chrome.com/docs/ai/render-llm-responses)
- [third party, Apr 2026] Retrieved content can inject UI; show source attribution and keep high-risk confirmation outside the generated surface. — [tianpan.co](https://tianpan.co/blog/2026-04-27-generative-ui-production-discipline)

**Measurement traps**
- [measured, Jul 2026] A fixed 300 ms wait for "render finished" flagged valid turns as failures; waiting for output to go quiet fixed it. Test ordering made a mini model look slower than its full-size sibling until requests were round-robined. — [VGV blog](https://verygood.ventures/blog/benchmarking-llms-for-gen-ui.md)

### Inferences
- Failure handling splits by where the contract lives: catalog formats can drop or default a bad node and still show the rest; a single nested JSON value or a model-written script tends to fail whole. That is the reliability argument for flat, per-unit formats, independent of token count.
- Structural errors look largely solved for closed catalogs on current models (question 7); the open problems are the quiet ones — wrong data, wrong action wiring, poor layout — which no validator in these sources catches and which need evals or human review.
- "Reserve the size first" (initial height, placeholders, buffered root) is the common answer to layout shift across otherwise different systems.

### Gaps
- No GitHub issue was found that documents a specific streaming/validation bug in A2UI, json-render or OpenUI renderers; the searches returned framework docs rather than issue threads.
- No published production error rates (percentage of turns needing a retry or repair) from any vendor; Thesys's "often meant retries" is unquantified.
- No source quantifies the cost of the validate-and-self-correct loop (extra round trips, added latency) in A2UI.
