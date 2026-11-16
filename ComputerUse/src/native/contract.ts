import { z } from 'zod';
import { MAX_CODE_BYTES, MAX_EXECUTION_MS } from '../shared/resource-limits.js';
import type { DiagnosticEvent } from '../diagnostics/journal.js';
// Validate only the Oko envelope/target. Native operation options are validated
// by the pinned driver, not a second copy of its operation schemas.
export const methodNames = [
  'list_apps',
  'list_windows',
  'get_app',
  'get_app_state',
  'query_elements',
  'click',
  'double_click',
  'press_key',
  'hotkey',
  'scroll',
  'select_text',
  'set_value',
  'type_text',
] as const;
export type NativeMethod = (typeof methodNames)[number];
export const observationMethods: readonly NativeMethod[] = [
  'list_apps',
  'list_windows',
  'get_app',
  'get_app_state',
  'query_elements',
];
const app = z.string().trim().min(1);
const appSelector = z.union([
  app,
  z
    .object({
      pid: z.number().int().positive().safe(),
      windowId: z.number().int().positive().safe(),
    })
    .strict(),
]);
const target = z.union([
  z.number().int().nonnegative().safe(),
  z.string().regex(/^s[0-9a-f]{8}:\d+$/),
  z.tuple([z.number().finite(), z.number().finite()]),
]);
const options = z.record(z.unknown()).optional();
const action = { app, target: target.optional(), options };
export const MAX_AX_ELEMENTS = 1000;
export const MAX_AX_QUERY_TEXT = 256;
const searchText = z.string().trim().min(1).max(MAX_AX_QUERY_TEXT);
export const nativeSchemas = {
  list_apps: z.object({}).strict(),
  list_windows: z.object({}).strict(),
  get_app: z.object({ app: appSelector }).strict(),
  get_app_state: z
    .object({
      app,
      include_accessibility_tree: z.boolean(),
      include_screenshot: z.boolean(),
      options,
    })
    .strict(),
  query_elements: z
    .object({
      app,
      role: searchText.optional(),
      name: searchText.optional(),
      text: searchText.optional(),
      id: searchText.optional(),
      within: searchText.optional(),
    })
    .strict()
    .refine(
      (value) => Boolean(value.role || value.name || value.text || value.id || value.within),
      'Provide a role, name, text, id, or within',
    ),
  click: z.object({ ...action, target }).strict(),
  double_click: z.object({ app, target }).strict(),
  press_key: z.object({ ...action, key: z.unknown() }).strict(),
  hotkey: z.object({ ...action, keys: z.unknown() }).strict(),
  scroll: z
    .object({ ...action, target, direction: z.unknown(), amount: z.unknown().optional() })
    .strict(),
  select_text: z.object({ ...action, target, text: z.unknown() }).strict(),
  set_value: z.object({ app, target, value: z.unknown() }).strict(),
  type_text: z.object({ ...action, text: z.unknown() }).strict(),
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
  deliveredCount?: number;
  // Agent-facing native evidence only. The journal never persists this payload.
  result?: Record<string, unknown>;
  message?: string;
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
export class NativeOperationError extends Error {
  constructor(
    message: string,
    readonly nativeResult: Record<string, unknown>,
    readonly noInput = false,
  ) {
    super(message);
  }
  // The macOS type_text error uses delivered_chars; the typed result uses
  // delivery.delivered_count. A zero readback is not proof of no input.
  get deliveredPartial(): boolean {
    const r = this.nativeResult;
    const count =
      (r.delivery as { delivered_count?: unknown } | undefined)?.delivered_count ??
      r.delivered_chars;
    return (
      r.effect === 'partial' &&
      typeof count === 'number' &&
      Number.isSafeInteger(count) &&
      count > 0
    );
  }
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
