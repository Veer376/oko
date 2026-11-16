import { randomUUID } from 'node:crypto';
import {
  MAX_AX_ELEMENTS,
  MAX_AX_QUERY_TEXT,
  NoDispatchError,
  NativeOperationError,
  type NativeMethod,
  type NativeCallRecord,
  type NativeProvider,
  type DispatchContext,
} from './contract.js';
import { UpstreamClient, type UpstreamClientOptions } from './client.js';
import {
  MAX_TEXT_ITEM_BYTES,
  MAX_IMAGE_BYTES,
  boundedWireBytes,
} from '../shared/resource-limits.js';

type ObjectValue = Record<string, any>;
type Connection = Pick<UpstreamClient, 'call' | 'revoke' | 'close' | 'hasTool'>;
type Binding = {
  handle: string;
  pid: number;
  windowId: number;
  bundleId: string;
  title: string;
  snapshot?: string;
  capture?: string;
  rows: Set<number>;
};
const object = (value: unknown): ObjectValue =>
  value && typeof value === 'object' && !Array.isArray(value) ? (value as ObjectValue) : {};
const positive = (value: unknown): value is number =>
  Number.isSafeInteger(value) && Number(value) > 0;
const MAX_WINDOW_HINTS = 8;
const withoutBidiControls = (name: string): string => name.replace(/\p{Bidi_Control}/gu, '');

/** Pick once, only when the inventory establishes an unambiguous winner. */
function initialWindow(windows: ObjectValue[]): ObjectValue | undefined {
  if (windows.length === 1) return windows[0];
  if (windows.some((window) => typeof window.is_on_screen !== 'boolean')) return;
  const visible = windows.filter((window) => window.is_on_screen);
  if (visible.length === 1) return visible[0];
  if (!visible.length || visible.some((window) => !Number.isSafeInteger(window.z_index))) return;
  const ranked = visible.sort((a, b) => b.z_index - a.z_index);
  if (ranked[0].z_index > ranked[1].z_index) return ranked[0];
}

function windowChoiceRequired(windows: ObjectValue[]): NoDispatchError {
  const choices = windows.slice(0, MAX_WINDOW_HINTS).map((window) => ({
    pid: window.pid,
    windowId: window.window_id,
    title: typeof window.title === 'string' ? window.title.slice(0, 80) : '',
  }));
  const remaining = windows.length - choices.length;
  return new NoDispatchError(
    'App has no clear frontmost window; choose the intended window with cua.getApp({pid,windowId}). ' +
      'Candidates: ' +
      JSON.stringify(choices) +
      (remaining ? ` (${remaining} more; use cua.listWindows() for the full inventory.)` : ''),
  );
}

// Only agent-facing receipts carry UI content. The journal uses closed metadata fields.
function receipt(
  tool: string,
  value: ObjectValue,
  outcome: NativeCallRecord['outcome'],
  requestedDelivery: NativeCallRecord['requestedDelivery'],
  message?: string,
): NativeCallRecord {
  const count =
    value.delivery?.delivered_count ??
    (value.effect === 'partial' ? value.delivered_chars : undefined);
  return {
    tool,
    outcome,
    requestedDelivery,
    ...(value.delivery?.mode ? { actualDelivery: value.delivery.mode } : {}),
    ...(typeof value.route === 'string' ? { route: value.route } : {}),
    ...(typeof value.effect === 'string' ? { effect: value.effect } : {}),
    ...(Number.isSafeInteger(count) && count >= 0 ? { deliveredCount: count } : {}),
    ...(message ? { message } : {}),
    result: value,
  };
}

/** Adapts our persistent facade to the public Driver protocol. No fallback input. */
export class UpstreamNativeProvider implements NativeProvider {
  private readonly client: Connection;
  private readonly bindings = new Map<string, Binding>();
  private closed = false;
  private revision = 0;
  constructor(
    options: UpstreamClientOptions & {
      coordinatePolicy?: 'allow' | 'deny';
      selectedApps?: string[];
    },
    client?: Connection,
  ) {
    this.client = client ?? new UpstreamClient(options);
    this.options = options;
  }
  private readonly options: { coordinatePolicy?: 'allow' | 'deny'; selectedApps?: string[] };
  private admit(context: DispatchContext, revision: number): void {
    context.authorize?.();
    if (this.closed || context.signal.aborted || revision !== this.revision)
      throw new NoDispatchError('Native generation retired; observe a fresh target before input');
  }
  private async invoke(
    tool: string,
    args: ObjectValue,
    context: DispatchContext,
    revision: number,
  ): Promise<{ value: ObjectValue; images: any[] }> {
    this.admit(context, revision);
    const result = await this.client.call(tool, args, context.signal);
    // Do not let an old response publish a handle or feed a later operation.
    if (this.closed || context.signal.aborted || revision !== this.revision)
      throw new Error('Upstream response belongs to a retired execution; effects may be unknown');
    context.authorize?.();
    let value = object(result.structuredContent);
    if (!Object.keys(value).length) {
      for (const part of result.content ?? [])
        if (part.type === 'text') {
          try {
            value = object(JSON.parse(part.text));
            if (Object.keys(value).length) break;
          } catch {
            /* structured text is optional */
          }
        }
    }
    if (
      result.isError ||
      value.status === 'refused' ||
      value.effect === 'refused' ||
      value.refusal ||
      value.error
    ) {
      const code = String(
        value.error?.code ?? value.refusal?.code ?? value.code ?? 'upstream_failure',
      );
      const detail =
        (result.content ?? [])
          .filter((part: any) => part.type === 'text')
          .map((part: any) => part.text)
          .join('\n') ||
        value.error?.hint ||
        value.refusal?.message ||
        value.hint ||
        value.message ||
        value.detail ||
        '';
      const message = 'Upstream ' + tool + ': ' + code + (detail ? '; ' + detail : '');
      const read = ['list_apps', 'list_windows', 'get_window_state', 'run_script'].includes(tool);
      const noInput =
        read ||
        (value.status === 'refused' &&
          typeof value.refusal?.code === 'string' &&
          value.delivery === undefined &&
          value.execution_state !== 'unknown') ||
        (code === 'invalid_arguments' &&
          value.tool === tool &&
          typeof value.detail === 'string' &&
          value.effect === undefined &&
          value.execution_state === undefined) ||
        (value.effect === 'refused' &&
          value.delivery === undefined &&
          value.evidence === undefined &&
          (value.dispatched === false ||
            (typeof value.error?.code === 'string' &&
              ['accessibility', 'synthetic_events', 'system_api', 'global_input'].includes(
                value.route,
              ) &&
              tool !== 'select_text') ||
            (tool === 'select_text' &&
              [
                'text_not_found',
                'ambiguous_text_match',
                'selection_not_settable',
                'unsupported_platform',
                'invalid_arguments',
              ].includes(code))));
      if (read || tool === 'launch_app')
        context.recordNativeCall?.(
          receipt(tool, value, noInput ? 'refused' : 'unknown', 'unspecified', message),
        );
      throw new NativeOperationError(message, value, noInput);
    }
    if (tool === 'launch_app')
      context.recordNativeCall?.(receipt(tool, value, 'completed', 'unspecified'));
    return { value, images: (result.content ?? []).filter((part: any) => part.type === 'image') };
  }
  private allowed(bundleId: string): void {
    if (this.options.selectedApps?.length && !this.options.selectedApps.includes(bundleId))
      throw new NoDispatchError('Application is outside the configured upstream app scope');
  }
  private async apps(context: DispatchContext, revision: number): Promise<ObjectValue[]> {
    const { value } = await this.invoke('list_apps', {}, context, revision);
    if (!Array.isArray(value.apps))
      throw new NoDispatchError('Upstream application inventory is malformed');
    return value.apps.map(object);
  }
  private async windows(
    pid: number | undefined,
    context: DispatchContext,
    revision: number,
  ): Promise<ObjectValue[]> {
    const { value } = await this.invoke(
      'list_windows',
      pid === undefined ? {} : { pid },
      context,
      revision,
    );
    if (!Array.isArray(value.windows))
      throw new NoDispatchError('Upstream window inventory is malformed');
    return value.windows
      .map(object)
      .filter(
        (w) =>
          positive(w.pid) &&
          positive(w.window_id) &&
          (pid === undefined || w.pid === pid) &&
          (w.layer === undefined || w.layer === 0),
      );
  }
  private async resolve(
    selector: unknown,
    context: DispatchContext,
    revision: number,
  ): Promise<Binding> {
    const apps = await this.apps(context, revision);
    let app: ObjectValue;
    let window: ObjectValue;
    if (selector && typeof selector === 'object') {
      const selected = object(selector);
      if (!positive(selected.pid) || !positive(selected.windowId))
        throw new NoDispatchError('Exact target needs pid and windowId');
      const matches = apps.filter((a) => a.pid === selected.pid && a.running === true);
      if (matches.length !== 1)
        throw new NoDispatchError('Exact app process unavailable or ambiguous');
      app = matches[0];
      this.allowed(String(app.bundle_id ?? ''));
      const matchesWindows = (await this.windows(selected.pid, context, revision)).filter(
        (w) => w.window_id === selected.windowId,
      );
      if (matchesWindows.length !== 1) throw new NoDispatchError('Exact app window unavailable');
      window = matchesWindows[0];
    } else {
      if (typeof selector !== 'string' || !selector.trim())
        throw new NoDispatchError('App selector unavailable');
      let matches = apps.filter(
        (a) => a.bundle_id === selector || a.name === selector || a.launch_path === selector,
      );
      if (!matches.length) {
        // macOS display names may contain direction marks (e.g. U+200E in WhatsApp).
        // Ignore them only for display-name lookup, never for app identity or scope.
        const name = withoutBidiControls(selector);
        if (name) {
          matches = apps.filter(
            (a) => typeof a.name === 'string' && withoutBidiControls(a.name) === name,
          );
          if (matches.length > 1)
            throw new NoDispatchError(
              'App display name is ambiguous; use cua.listWindows() and cua.getApp({pid,windowId})',
            );
        }
      }
      let candidates: ObjectValue[] | undefined;
      if (matches.length === 1) app = matches[0];
      else {
        // Embedded CLI/helper apps may share the desktop app's display name.
        // Resolve only a unique running window owner, never the first process.
        const running = matches.filter((a) => a.running === true && positive(a.pid));
        const owners = [];
        for (const candidate of running) {
          const owned = await this.windows(candidate.pid, context, revision);
          if (owned.length) owners.push({ app: candidate, windows: owned });
        }
        if (owners.length !== 1)
          throw new NoDispatchError(
            'App selector missing or ambiguous; use cua.listWindows() and cua.getApp({pid,windowId})',
          );
        app = owners[0].app;
        candidates = owners[0].windows;
      }
      this.allowed(String(app.bundle_id ?? ''));
      if (app.running !== true || !positive(app.pid)) {
        const launched = await this.invoke(
          'launch_app',
          app.bundle_id ? { bundle_id: app.bundle_id } : { name: app.launch_path ?? app.name },
          context,
          revision,
        );
        if (!positive(launched.value.pid))
          throw new NoDispatchError('Launched app has no ready process; observe inventory again');
        app = { ...app, pid: launched.value.pid, running: true };
      }
      const available = candidates ?? (await this.windows(app.pid, context, revision));
      if (!available.length)
        throw new NoDispatchError(
          'App has no eligible window; observe cua.listWindows() before attempting another launch',
        );
      const chosen = initialWindow(available);
      if (!chosen) throw windowChoiceRequired(available);
      window = chosen;
    }
    this.admit(context, revision);
    const binding: Binding = {
      handle: 'upstream:' + randomUUID(),
      pid: app.pid,
      windowId: window.window_id,
      bundleId: String(app.bundle_id ?? ''),
      title: String(window.title ?? ''),
      rows: new Set(),
    };
    this.bindings.set(binding.handle, binding);
    return binding;
  }
  private async validate(
    binding: Binding,
    context: DispatchContext,
    revision: number,
  ): Promise<void> {
    const apps = await this.apps(context, revision);
    if (
      !apps.some(
        (a) => a.pid === binding.pid && a.bundle_id === binding.bundleId && a.running === true,
      )
    )
      throw new NoDispatchError('Bound app process changed; no input sent');
    this.allowed(binding.bundleId);
    if (
      !(await this.windows(binding.pid, context, revision)).some(
        (w) => w.window_id === binding.windowId,
      )
    )
      throw new NoDispatchError('Bound window closed; no input sent');
  }
  private target(binding: Binding, target: unknown): ObjectValue {
    if (typeof target === 'number' || typeof target === 'string') {
      const token = typeof target === 'string' ? /^(s[0-9a-f]{8}):(\d+)$/.exec(target) : undefined;
      const index = typeof target === 'number' ? target : token ? Number(token[2]) : undefined;
      if (
        !binding.snapshot ||
        index === undefined ||
        !binding.rows.has(index) ||
        (token && token[1] !== binding.snapshot)
      )
        throw new NoDispatchError(
          'Element not present in this binding’s latest snapshot; observe again',
        );
      return { element_token: binding.snapshot + ':' + index };
    }
    if (Array.isArray(target)) {
      if (this.options.coordinatePolicy !== 'allow')
        throw new NoDispatchError('Coordinate input is disabled');
      if (!binding.capture)
        throw new NoDispatchError('Coordinate input needs a fresh screenshot capture');
      return {
        pid: binding.pid,
        window_id: binding.windowId,
        x: target[0],
        y: target[1],
        capture_id: binding.capture,
      };
    }
    if (target !== undefined)
      throw new NoDispatchError('Invalid target; no fallback to current focus');
    return { pid: binding.pid, window_id: binding.windowId };
  }

  private nativeOptions(args: ObjectValue): ObjectValue {
    const options = object(args.options);
    // These fields change Oko authority, addressing, capture ownership or create
    // file side effects. Ordinary native operation options pass through untouched.
    const owned = [
      'app',
      'pid',
      'window_id',
      'windowId',
      'target',
      'scope',
      'session',
      'element_token',
      'element_index',
      'x',
      'y',
      'capture_id',
      'from_zoom',
      'screenshot_out_file',
      'debug_image_out',
      'capture_mode',
      'coordinate_frame',
      'include_accessibility_tree',
      'include_screenshot',
      'tree_format',
      'since',
    ];
    for (const key of Object.keys(options))
      if (key.startsWith('_') || owned.includes(key) || Object.hasOwn(args, key))
        throw new NoDispatchError('Option is owned by the bound operation: ' + key);
    if ('dispatch' in options)
      throw new NoDispatchError('Use delivery_mode; foreground delivery is unavailable');
    if (options.delivery_mode !== undefined && options.delivery_mode !== 'background')
      throw new NoDispatchError('Foreground delivery is unavailable; no input sent');
    return options;
  }

  private observationSize(value: unknown): void {
    if (boundedWireBytes(value) > MAX_TEXT_ITEM_BYTES)
      throw new NoDispatchError(
        'Observation exceeds output limit; request a narrower query or max_elements',
      );
  }

  private clearObservations(binding: Binding): void {
    for (const other of this.bindings.values())
      if (other.pid === binding.pid && other.windowId === binding.windowId) {
        other.snapshot = undefined;
        other.capture = undefined;
        other.rows = new Set();
      }
  }

  private async queryElements(
    binding: Binding,
    args: ObjectValue,
    context: DispatchContext,
    revision: number,
  ): Promise<unknown> {
    if (!this.client.hasTool('run_script'))
      throw new NoDispatchError(
        'Driver does not expose selector search; use app.getAXState({query})',
      );
    const { role, name, text, id, within } = args;
    const needsExactProof = id !== undefined || within !== undefined;
    // Values are JSON data, never model-written driver script or target selectors.
    const script =
      `const app = await cua.getApp(${JSON.stringify({ pid: binding.pid, windowId: binding.windowId })});` +
      `return {pid: app.pid, windowId: app.windowId, matches: await app.query(${JSON.stringify({ role, name, text, id, within })})};`;
    const { value } = await this.invoke(
      'run_script',
      { script, timeout_ms: 8000, max_calls: 8 },
      context,
      revision,
    );
    const result = object(value.value);
    const invalid = () =>
      new NoDispatchError('Driver returned an unverified selector search result');
    if (
      value.ok !== true ||
      result.pid !== binding.pid ||
      result.windowId !== binding.windowId ||
      !Array.isArray(result.matches) ||
      result.matches.length > 50
    )
      throw invalid();
    let snapshot: string | undefined;
    const rows = new Set<number>();
    const matches = result.matches.map((row: unknown) => {
      const item = object(row);
      if (object(item.window).window_id !== binding.windowId) throw invalid();
      if (needsExactProof && (item.selector_verified !== true || item.display_only === true))
        throw new NoDispatchError(
          'Installed Driver cannot verify id/within selectors; no target authorized',
        );
      if (id !== undefined && item.identifier !== id) throw invalid();
      if (within !== undefined) {
        const wanted = String(within)
          .split('>')
          .map((s) => s.trim())
          .filter(Boolean);
        const ancestors = item.ancestor_labels;
        if (
          !Array.isArray(ancestors) ||
          ancestors.length < wanted.length ||
          !wanted.every((label, i) => ancestors[ancestors.length - wanted.length + i] === label)
        )
          throw invalid();
      }
      const match: ObjectValue = { ...item };
      if (item.display_only !== true) {
        const token =
          typeof item.element_token === 'string' &&
          /^(s[0-9a-f]{8}):(\d+)$/.exec(item.element_token);
        if (
          !token ||
          !Number.isSafeInteger(Number(token[2])) ||
          (snapshot && snapshot !== token[1])
        )
          throw invalid();
        snapshot = token[1];
        rows.add(Number(token[2]));
      }
      return match;
    });
    const output = { matches, completeness: 'unknown' };
    this.observationSize(output);
    binding.snapshot = snapshot;
    binding.rows = rows;
    return output;
  }
  async call(method: NativeMethod, args: ObjectValue, context: DispatchContext): Promise<unknown> {
    const revision = this.revision;
    this.admit(context, revision);
    if (method === 'list_apps')
      return (await this.apps(context, revision))
        .filter(
          (a) =>
            !this.options.selectedApps?.length || this.options.selectedApps.includes(a.bundle_id),
        )
        .map((a) => ({
          id: a.bundle_id || a.launch_path,
          displayName: a.name,
          isRunning: a.running,
          pid: a.pid,
        }));
    if (method === 'list_windows') {
      const apps = await this.apps(context, revision);
      const permitted = new Set(
        apps
          .filter(
            (a) =>
              !this.options.selectedApps?.length || this.options.selectedApps.includes(a.bundle_id),
          )
          .map((a) => a.pid),
      );
      return (await this.windows(undefined, context, revision))
        .filter((w) => permitted.has(w.pid))
        .map((w) => ({ pid: w.pid, windowId: w.window_id, title: w.title, app: w.app_name }));
    }
    if (method === 'get_app') {
      const binding = await this.resolve(args.app, context, revision);
      const canCapture = this.client.hasTool('get_window_state');
      const coordinates = this.options.coordinatePolicy === 'allow' && canCapture;
      return {
        handle: binding.handle,
        pid: binding.pid,
        windowId: binding.windowId,
        title: binding.title,
        capabilities: {
          windowBinding: 'exact',
          delivery: 'background_only',
          coordinates,
          getAXState: canCapture,
          getScreenshot: canCapture,
          getAXStateAndScreenshot: canCapture,
          query: this.client.hasTool('run_script'),
          doubleClick:
            this.client.hasTool('double_click') || (coordinates && this.client.hasTool('click')),
          ...Object.fromEntries(
            Object.entries({
              click: 'click',
              typeText: 'type_text',
              pressKey: 'press_key',
              hotkey: 'hotkey',
              scroll: 'scroll',
              setValue: 'set_value',
              selectText: 'select_text',
            }).map(([api, tool]) => [api, this.client.hasTool(tool)]),
          ),
        },
      };
    }
    const binding = this.bindings.get(args.app);
    if (!binding) throw new NoDispatchError('Stale upstream target; bind and observe again');
    // Keep a candidate map only for an image refresh. Revoke everyone else's
    // copy before even validating the window; a failed refresh must not leave
    // old targets actionable. Only the native same-snapshot receipt restores it.
    const previous =
      method === 'get_app_state' && !args.include_accessibility_tree
        ? { snapshot: binding.snapshot, rows: binding.rows }
        : undefined;
    if (method === 'get_app_state' || method === 'query_elements') this.clearObservations(binding);
    try {
      await this.validate(binding, context, revision);
    } catch (error) {
      this.clearObservations(binding);
      throw error;
    }
    if (method === 'query_elements') return this.queryElements(binding, args, context, revision);
    const options = this.nativeOptions(args);
    if (method === 'get_app_state') {
      if (typeof options.query === 'string' && options.query.length > MAX_AX_QUERY_TEXT)
        throw new NoDispatchError('AX query exceeds the ' + MAX_AX_QUERY_TEXT + ' character limit');
      if (
        options.max_elements !== undefined &&
        (!Number.isInteger(options.max_elements) ||
          options.max_elements < 1 ||
          options.max_elements > MAX_AX_ELEMENTS)
      )
        throw new NoDispatchError('max_elements must be an integer from 1 to ' + MAX_AX_ELEMENTS);
      if (!this.client.hasTool('get_window_state'))
        throw new NoDispatchError('Driver does not expose get_window_state');
      const observed = await this.invoke(
        'get_window_state',
        {
          ...(options.full_output ? { max_elements: MAX_AX_ELEMENTS } : {}),
          ...options,
          pid: binding.pid,
          window_id: binding.windowId,
          include_accessibility_tree: args.include_accessibility_tree,
          include_screenshot: args.include_screenshot,
          tree_format: 'both',
        },
        context,
        revision,
      );
      const state = observed.value;
      const sid = state.snapshot_id;
      if (
        state.pid !== binding.pid ||
        state.window_id !== binding.windowId ||
        (sid !== undefined &&
          sid !== null &&
          (typeof sid !== 'string' || !/^s[0-9a-f]{8}$/.test(sid)))
      )
        throw new NoDispatchError('Upstream snapshot identity is unverified');
      this.observationSize(state);
      const image =
        args.include_screenshot &&
        observed.images.find(
          (i: any) =>
            ['image/png', 'image/jpeg', 'image/webp'].includes(i.mimeType) &&
            typeof i.data === 'string' &&
            i.data.length,
        );
      if (image && Buffer.byteLength(image.data, 'base64') > MAX_IMAGE_BYTES)
        throw new NoDispatchError('Screenshot exceeds image limit; reduce max_dimension');
      if (!args.include_accessibility_tree && !image) {
        context.recordNativeCall?.(receipt('get_window_state', state, 'refused', 'unspecified'));
        throw new NativeOperationError(
          'Screenshot unavailable; ' + (state.degraded_reason ?? 'driver returned no image'),
          state,
          true,
        );
      }
      if (sid && options.display_only !== true) {
        if (args.include_accessibility_tree) {
          // A degraded read without a snapshot can still contain useful evidence.
          // Never recover authority from display-only rows or rendered text.
          const rows = new Set<number>();
          for (const row of Array.isArray(state.elements) ? state.elements : []) {
            if (
              row?.display_only === true ||
              !Number.isSafeInteger(row?.element_index) ||
              row.element_index < 0
            )
              continue;
            if (
              row.element_token !== undefined &&
              row.element_token !== null &&
              row.element_token !== sid + ':' + row.element_index
            )
              throw new NoDispatchError(
                'Upstream element token does not match the observed snapshot',
              );
            rows.add(row.element_index);
          }
          binding.rows = rows;
        } else if (
          state.screenshot_refreshed_snapshot === true &&
          previous &&
          previous.snapshot === sid &&
          !state.invalidated_snapshot_ids?.includes(sid)
        ) {
          binding.rows = previous.rows;
        }
        binding.snapshot = sid;
        if (image && typeof state.capture_id === 'string') binding.capture = state.capture_id;
      }
      return {
        state,
        ...(image ? { screenshotBytes: Array.from(Buffer.from(image.data, 'base64')) } : {}),
      };
    }
    const addressed = this.target(binding, args.target);
    if (['set_value', 'select_text'].includes(method) && !addressed.element_token)
      throw new NoDispatchError(method + ' requires an observed element target');
    let tool: string = method;
    const payload: ObjectValue = { ...options, ...addressed };
    if (method === 'double_click' && addressed.x !== undefined) {
      // Native double_click delegates pixels to click(count:2), but its public
      // schema cannot carry capture_id. Use the equivalent capture-bound route.
      tool = 'click';
      payload.count = 2;
    }
    if (tool !== 'click') delete payload.capture_id;
    for (const key of ['text', 'key', 'keys', 'value', 'direction', 'amount'])
      if (args[key] !== undefined) payload[key] = args[key];
    if (!['select_text', 'set_value'].includes(tool)) payload.delivery_mode = 'background';
    if (!this.client.hasTool(tool))
      throw new NoDispatchError('Driver does not expose ' + tool + '; no input sent');
    this.admit(context, revision);
    const requestedDelivery = payload.delivery_mode === 'background' ? 'background' : 'unspecified';
    try {
      const { value } = await this.invoke(tool, payload, context, revision);
      if (tool === 'select_text') {
        const match = object(value.match_range),
          range = object(value.range),
          kind = payload.selection_type ?? 'text';
        const location = kind === 'cursor_after' ? match.location + match.length : match.location;
        const length = kind === 'text' ? String(args.text).length : 0;
        const index = Number(String(addressed.element_token).split(':')[1]);
        if (
          value.verified !== true ||
          value.effect !== 'confirmed' ||
          value.pid !== binding.pid ||
          value.window_id !== binding.windowId ||
          value.element_index !== index ||
          value.selection_type !== kind ||
          !Number.isSafeInteger(match.location) ||
          match.location < 0 ||
          match.length !== String(args.text).length ||
          range.location !== location ||
          range.length !== length ||
          value.selected_text !== (kind === 'text' ? args.text : '')
        )
          throw new NativeOperationError(
            'Upstream selection receipt is unverified or targets a different element; effects may be unknown; observe before retrying',
            value,
          );
      } else if (
        !['confirmed', 'partial', 'unverifiable', 'suspected_noop'].includes(value.effect) ||
        typeof value.route !== 'string'
      ) {
        throw new NativeOperationError(
          'Upstream action receipt is missing its effect or route; effects may be unknown',
          value,
        );
      }
      context.recordNativeCall?.(receipt(tool, value, 'completed', requestedDelivery));
      return value;
    } catch (error) {
      const noInput =
        error instanceof NoDispatchError ||
        (error instanceof NativeOperationError && error.noInput);
      const native = error instanceof NativeOperationError ? error : undefined;
      context.recordNativeCall?.(
        receipt(
          tool,
          native?.nativeResult ?? {},
          noInput ? 'refused' : native?.deliveredPartial ? 'completed' : 'unknown',
          requestedDelivery,
          native?.message,
        ),
      );
      throw error;
    }
  }
  async revoke(): Promise<void> {
    ++this.revision;
    this.bindings.clear();
    await this.client.revoke();
  }
  async close(): Promise<void> {
    this.closed = true;
    ++this.revision;
    this.bindings.clear();
    await this.client.close();
  }
}
