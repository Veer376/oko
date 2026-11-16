// Bundled with the facade so reference and implementation ship together.
export const nativeDocumentation = `## Computer Use

Control authorized macOS windows through Companion. JavaScript provides \`cua\`, \`nodeRepl\` and top-level \`await\`. Bindings persist across cells in the current control session. In Oko the session ends with the accepted user turn; bind and observe again on the next turn. Reset, Stop and execution timeout also clear bindings.

Start with \`await cua.rewriteDocumentation()\`. It emits this reference once per cell without observing UI or resetting bindings. Read it again after context compaction when needed.

## Binding and observations

\`\`\`typescript
type Target = number | string | [number, number]; // observed row, native token, screenshot coordinates
// Native fields are preserved; completeness/degradation metadata may vary by read.
type AXState = {
  pid: number; window_id: number; snapshot_id?: string;
  elements?: Record<string, unknown>[];
  tree_markdown?: string;
  elements_complete?: boolean;
  truncated?: boolean;
  degraded_reason?: string;
  [key: string]: unknown;
};

cua.listApps({emit?: boolean});    // app inventory: id, displayName, isRunning, pid
cua.listWindows({emit?: boolean}); // window inventory: pid, windowId, title, app
cua.getApp(nameOrBundleIdOrPath | {pid, windowId});
cua.rewriteDocumentation();

app.getAXState(options?);              // AXState
app.getScreenshot(options?);           // Uint8Array; throws if image unavailable
app.getAXStateAndScreenshot(options?); // {state: AXState, screenshot?: Uint8Array}
app.query({role?, name?, text?, id?, within?}, {emit?: boolean});
\`\`\`

\`getApp\` selects and pins an exact window and returns \`pid\`, \`windowId\`, \`title\` and read-only \`capabilities\`. It does not capture or emit AX or images. A string selector can launch an authorized closed app. Ambiguous windows require explicit selection from inventory. A failed binding may already have launched the app; do not repeat the launch blindly. Closed windows and replaced processes require a fresh binding.

Choose AX, screenshot or both according to the target and the effect you need to verify. Getters emit by default; \`{emit:false}\` returns data without printing it. AX getters return structured objects, not strings. Use \`elements\` for identity, values and targets; \`tree_markdown\` is the text presentation. Images are emitted separately, never as JSON bytes.

Observation options use native names, including \`query\`, \`max_elements\` (1..1000), \`max_depth\`, \`timeout_ms\`, \`max_dimension\` and \`screenshot_format\`. The getter owns modality and requests full AX maps. A query-filtered or bounded read can be partial; a missing row does not prove absence. Oversized output fails explicitly: narrow the query or node budget instead of treating shortened text as an exact value. JPEG reads may lack the capture ID needed for coordinate input.

\`query\` searches the pinned window and returns \`{matches, completeness:"unknown"}\`. Matches preserve native names such as \`element_token\`, \`identifier\`, \`ancestor_labels\`, \`label\`, \`value\`, \`frame\` and \`display_only\`. Results are limited to 50. \`id\` matches an exact AX identifier; \`within\` is an ordered root-to-parent suffix of ancestor labels, such as \`"Compose > Reply"\`. Each selector is at most 256 characters; provide at least one. An installed driver must prove exact selectors. Multiple matches are ambiguous; display-only rows are readable evidence, not action targets.

Use indices/tokens only from the binding's current observation. AX reads and queries replace the previous row map; observations through another binding can invalidate it. Screenshot-only reads preserve rows only when native snapshot metadata confirms validity. Coordinate input requires the current bound screenshot and enabled coordinate policy. Index 0 has no special focus meaning.

## Actions

\`\`\`typescript
app.click(target, options?);                 // native button, action, modifier, pixel count
app.doubleClick(target);
app.typeText(text, target?, options?);       // native delay_ms, background delivery
app.pressKey(key, target?, options?);        // one key; native modifiers array optional
app.hotkey(keys, target?, options?);         // e.g. ["cmd", "f"]
app.scroll(target, direction, amount?, options?); // native by: "line" | "page"
app.setValue(elementTarget, value);
app.selectText(elementTarget, text, {prefix?, suffix?, selection_type?});
\`\`\`

Native operation options and errors retain their names. Explicit AX actions use \`click(target,{action:"press"})\`, \`show_menu\`, or another native-supported action observed on the target. Use \`doubleClick\` for an AX double-click; native \`click.count\` applies only to pixels. Scroll amount means native wheel notches/key repetitions, default 3; \`by\` defaults to \`line\`. Specify \`{by:"page"}\` for page units, which are not measured viewport heights.

Typing inserts text; \`setValue\` sets a control’s value. \`selectText\` supports \`text\`, \`cursor_before\` and \`cursor_after\` and verifies the exact UTF-16 range. Set/selection targets must be observed indices or tokens. Omitting a typing/key target uses current focus; successful AX activation alone does not prove keyboard focus. Explicit targeting uses the native driver, whose typing fallback does not guarantee field-safe focus: verify the resulting field and value before continuing.

Actions return native results. Inspect \`effect\`, \`route\`, \`delivery.mode\`, delivered counts, evidence, escalation and hints. Transport completion is not task success. Caught native errors expose \`code\`, \`hint\` and \`nativeResult\`; per-call tool receipts retain native results too. Proven refusals, partial delivery and unknown effects are distinct. Observe before retrying uncertain input; Stop or timeout does not undo earlier input.

Foreground delivery remains unavailable. A foreground request is refused, never silently converted to background. Bound methods own window/session identity, capture provenance and control policy; options cannot override them. There are no paste, drag, generic driver-call or browser APIs in this facade.

\`\`\`javascript
const app = await cua.getApp("Example App");
const state = await app.getAXState({emit:false});
// Select an unambiguous observed control, then pass its native token.
const fields = state.elements.filter(e => e.label === "Search" && e.element_token);
if (fields.length !== 1) throw new Error("Search target is ambiguous or unavailable");
const result = await app.typeText("query", fields[0].element_token);
nodeRepl.write(result);
await app.getAXStateAndScreenshot();
\`\`\`

After input, observe the requested effect. If the state is unchanged or the observation is inadequate, choose a route supported by fresh evidence rather than repeating equivalent input. Respect permission failures and the host's existing approval flow. Bindings, screenshots and tokens belong to their session; a new session requires fresh observation.
`;
