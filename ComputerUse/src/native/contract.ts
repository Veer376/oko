import { z } from 'zod';
import { MAX_CODE_BYTES, MAX_EXECUTION_MS } from '../shared/resource-limits.js';
import type { DiagnosticEvent } from '../diagnostics/journal.js';
export const methodNames = [
  'list_apps',
  'list_windows',
  'get_app_state',
  'click',
  'drag',
  'paste',
  'perform_secondary_action',
  'press_key',
  'scroll',
  'select_text',
  'set_value',
  'type_text',
] as const;
export type NativeMethod = (typeof methodNames)[number];
const app = z.string().trim().min(1);
const index = z.number().int().nonnegative().safe();
const appSelector = z.union([
  app,
  z
    .object({
      pid: z.number().int().positive().safe(),
      windowId: z.number().int().positive().safe(),
    })
    .strict(),
]);
const coordinate = z.number().finite();
const target = {
  element_index: index.optional(),
  x: coordinate.optional(),
  y: coordinate.optional(),
};
const duration = z.number().finite().min(0).max(30);
const direction = z.enum(['up', 'down', 'left', 'right', 'u', 'd', 'l', 'r']);
const targeted = (v: { element_index?: number; x?: number; y?: number }) =>
  v.element_index !== undefined
    ? v.x === undefined && v.y === undefined
    : v.x !== undefined && v.y !== undefined;
export const nativeSchemas = {
  list_apps: z.object({}).strict(),
  list_windows: z.object({}).strict(),
  get_app_state: z
    .object({
      app: appSelector,
      disableDiff: z.boolean().optional(),
      includeScreenshot: z.boolean().optional(),
    })
    .strict(),
  click: z
    .object({
      app,
      ...target,
      mouse_button: z.enum(['left', 'right', 'middle', 'l', 'r', 'm']).optional(),
      click_count: z.number().int().positive().safe().optional(),
      key: z.string().min(1).optional(),
      duration: duration.optional(),
    })
    .strict()
    .refine(targeted, 'Specify one index or an x/y pair'),
  drag: z
    .object({ app, from_x: coordinate, from_y: coordinate, to_x: coordinate, to_y: coordinate })
    .strict(),
  paste: z.object({ app, text: z.string(), format: z.enum(['text', 'md', 'html']) }).strict(),
  perform_secondary_action: z
    .object({ app, element_index: index, action: z.string().min(1) })
    .strict(),
  press_key: z.object({ app, key: z.string().min(1), duration: duration.optional() }).strict(),
  scroll: z
    .object({ app, ...target, direction, pages: z.number().finite().positive().max(50).optional() })
    .strict()
    .refine(targeted, 'Specify one index or an x/y pair')
    .refine(
      (v) => v.element_index === undefined || v.pages === undefined || Number.isInteger(v.pages),
      'Fractional pages require screenshot coordinates',
    ),
  select_text: z
    .object({
      app,
      element_index: index,
      text: z.string(),
      prefix: z.string().optional(),
      suffix: z.string().optional(),
      selection_type: z.enum(['text', 'cursor_before', 'cursor_after']).optional(),
    })
    .strict(),
  set_value: z.object({ app, element_index: index, value: z.string() }).strict(),
  type_text: z.object({ app, text: z.string() }).strict(),
};
export function validateNative(
  method: string,
  args: unknown,
): { method: NativeMethod; args: Record<string, unknown> } {
  if (!methodNames.includes(method as NativeMethod))
    throw new Error(`Unsupported native method: ${method}`);
  return {
    method: method as NativeMethod,
    args: nativeSchemas[method as NativeMethod].parse(args ?? {}),
  };
}
export const toolSchemas = {
  js: z
    .object({
      code: z
        .string()
        .max(MAX_CODE_BYTES)
        .refine(
          (value) => Buffer.byteLength(value, 'utf8') <= MAX_CODE_BYTES,
          'Code exceeds byte limit',
        ),
      title: z.string().min(1).max(80).optional(),
      timeout_ms: z.number().int().min(1).max(MAX_EXECUTION_MS).optional(),
    })
    .strict(),
  js_reset: z.object({}).strict(),
  js_add_node_module_dir: z.object({ path: z.string().min(1) }).strict(),
};
export type Content =
  { type: 'text'; text: string } | { type: 'image'; data: string; mimeType: string };
export interface NativeCallRecord {
  operationId?: string;
  tool: string;
  outcome: 'completed' | 'refused' | 'unknown';
  requestedDelivery: 'background' | 'foreground' | 'unspecified';
  actualDelivery?: 'background' | 'foreground' | 'not_applicable' | 'unknown';
  route?: string;
  effect?: string;
}
export interface DispatchContext {
  operationId: string;
  generation: number;
  signal: AbortSignal;
  authorize?: () => void;
  recordNativeCall?: (record: NativeCallRecord) => void;
  recordDiagnostic?: (event: DiagnosticEvent) => void;
}
export class NoDispatchError extends Error {
  readonly effects = 'none';
}
export interface NativeProvider {
  call(
    method: NativeMethod,
    args: Record<string, unknown>,
    context: DispatchContext,
  ): Promise<unknown>;
  revoke?(): Promise<void>;
  close?(): Promise<void>;
}
export const nativeDocumentation = `Native computer use: await cua.getState(), cua.listApps(), cua.getApp(name), cua.rewriteDocumentation(). Upstream provider additionally supports cua.listWindows() and cua.getApp({pid,windowId}); bindings pin one exact window and ambiguous multi-window names refuse. Upstream mode returns full snapshots; paste, drag, fractional scroll and held/modified clicks refuse explicitly. Upstream selectText requires a Driver advertising select_text; older Drivers refuse explicitly. selectText(elementIndex, text, {prefix?, suffix?, selectionType?: "text"|"cursor_before"|"cursor_after"}) changes the selection or caret without editing text; repeated matches require disambiguating prefix/suffix. It verifies AX range/text readback, not keyboard focus or rendered formatting. Read get_status for the selected provider. Bind an app first; inspect its AX tree or screenshot before acting. App methods: getAXState, getScreenshot, getAXStateAndScreenshot, click, drag, paste, pressKey, scroll, selectText, setValue, typeText, performSecondaryAction. Use nodeRepl.write(value) for text; await nodeRepl.emitImage(bytes) for images. Observations emit by default; pass {emit:false} to suppress output. Numeric indices refer to the latest native observation. Browser automation is not included in this native-only release; audio is unavailable. Hold/chord click and hold-key options currently reject explicitly. Scroll pages must be positive and at most50; fractional pages require screenshot coordinates. Stop/reset fences future dispatch but cannot prove cancellation of already-dispatched helper work; uncertain effects are not retried. MCP structuredContent.error reports code, phase, delivery, cleanup, recovery and correlationID. Follow recovery; policy expiry cannot be fixed by renaming the app. native_context_reset means that cell was not evaluated: create fresh bindings and observe again. MCP structuredContent.nativeCalls separates requested delivery from helper-reported actual delivery and effect; a completed call alone does not prove an application effect.`;
