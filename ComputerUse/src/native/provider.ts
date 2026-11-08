import { randomUUID } from 'node:crypto';
import {
  MAX_AX_ELEMENTS,
  NoDispatchError,
  type NativeMethod,
  type NativeProvider,
  type DispatchContext,
} from './contract.js';
import { UpstreamClient, type UpstreamClientOptions } from './client.js';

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
const unsupported = ['paste'] as const;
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
    if (result.isError || value.status === 'refused' || value.refusal || value.error) {
      const code = String(value.refusal?.code ?? value.code ?? 'upstream_failure');
      if (
        tool === 'select_text' &&
        value.effect === 'refused' &&
        [
          'text_not_found',
          'ambiguous_text_match',
          'selection_not_settable',
          'unsupported_platform',
          'invalid_arguments',
        ].includes(code)
      )
        throw new NoDispatchError('Upstream selection refused: ' + code);
      // An arbitrary Driver error may follow input. Never classify all errors as no-dispatch.
      // Our only run_script caller generates a fixed, read-only lookup.
      if (['list_apps', 'list_windows', 'get_window_state', 'run_script'].includes(tool))
        throw new NoDispatchError('Upstream observation refused: ' + code);
      throw new Error(
        'Upstream operation failed: ' + code + '; effects may be unknown; observe before retrying',
      );
    }
    if (tool === 'launch_app')
      context.recordNativeCall?.({
        tool,
        outcome: 'completed',
        requestedDelivery: 'unspecified',
        actualDelivery: 'not_applicable',
        effect: 'unverifiable',
      });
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
    if (typeof selector === 'string' && selector.startsWith('upstream:')) {
      const binding = this.bindings.get(selector);
      if (!binding) throw new NoDispatchError('Stale upstream target; bind and observe again');
      await this.validate(binding, context, revision);
      return binding;
    }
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
  private target(binding: Binding, args: ObjectValue): ObjectValue {
    if (args.element_index !== undefined) {
      if (!binding.snapshot || !binding.rows.has(args.element_index))
        throw new NoDispatchError('Element not present in latest snapshot; observe again');
      return { element_token: binding.snapshot + ':' + args.element_index };
    }
    if (args.x !== undefined) {
      if (this.options.coordinatePolicy === 'deny')
        throw new NoDispatchError('Coordinate input is disabled');
      if (!binding.capture)
        throw new NoDispatchError('Coordinate input needs a fresh screenshot capture');
      return {
        pid: binding.pid,
        window_id: binding.windowId,
        x: args.x,
        y: args.y,
        capture_id: binding.capture,
      };
    }
    return { pid: binding.pid, window_id: binding.windowId };
  }

  private clearObservations(binding: Binding, includeSelf: boolean): void {
    for (const other of this.bindings.values())
      if (
        (includeSelf || other !== binding) &&
        other.pid === binding.pid &&
        other.windowId === binding.windowId
      ) {
        other.snapshot = undefined;
        other.capture = undefined;
        other.rows.clear();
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
    // The driver's search takes a fresh snapshot, including on a zero-match read.
    this.clearObservations(binding, true);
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
      const match: ObjectValue = {};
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
        match.elementIndex = Number(token[2]);
        rows.add(match.elementIndex);
      }
      for (const key of ['role', 'label', 'value'])
        if (typeof item[key] === 'string') match[key] = item[key].slice(0, 512);
      if (typeof item.identifier === 'string') match.id = item.identifier.slice(0, 256);
      for (const key of ['enabled', 'selected'])
        if (typeof item[key] === 'boolean') match[key] = item[key];
      return match;
    });
    binding.snapshot = snapshot;
    binding.rows = rows;
    return { matches, completeness: 'unknown' };
  }
  async call(method: NativeMethod, args: ObjectValue, context: DispatchContext): Promise<unknown> {
    const revision = this.revision;
    this.admit(context, revision);
    if ((unsupported as readonly string[]).includes(method))
      throw new NoDispatchError(
        'unsupported_capability: upstream Driver does not expose ' +
          method +
          '; no substitute input sent',
      );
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
    const binding = await this.resolve(args.app, context, revision);
    if (method === 'query_elements') return this.queryElements(binding, args, context, revision);
    if (method === 'get_app_state') {
      // Request a full row map: a diff's elements omit unchanged rows, which
      // cannot replace the token map used by persistent numeric-index wrappers.
      const observed = await this.invoke(
        'get_window_state',
        {
          pid: binding.pid,
          window_id: binding.windowId,
          include_screenshot: args.includeScreenshot === true,
          tree_format: 'both',
          ...(args.max_elements === undefined ? {} : { max_elements: args.max_elements }),
          ...(args.query === undefined ? {} : { query: args.query }),
        },
        context,
        revision,
      );
      const state = observed.value;
      if (
        state.pid !== binding.pid ||
        state.window_id !== binding.windowId ||
        !/^s[0-9a-f]{8}$/.test(state.snapshot_id ?? '')
      )
        throw new NoDispatchError('Upstream snapshot identity is unverified');
      binding.snapshot = state.snapshot_id;
      binding.capture = typeof state.capture_id === 'string' ? state.capture_id : undefined;
      // Sibling wrappers for the same window must not keep an obsolete numeric-index map.
      this.clearObservations(binding, false);
      if (Array.isArray(state.elements))
        binding.rows = new Set(
          state.elements
            .map((e: any) => e.element_index)
            .filter((n: unknown) => Number.isSafeInteger(n)),
        );
      else
        binding.rows = new Set(
          [...String(state.tree_markdown ?? '').matchAll(/\[(\d+)\]/g)].map((m) => Number(m[1])),
        );
      const image = observed.images.find(
        (i: any) =>
          ['image/png', 'image/jpeg', 'image/webp'].includes(i.mimeType) &&
          typeof i.data === 'string',
      );
      const text = String(state.tree_diff ?? state.tree_markdown ?? '').replace(
        /^(⚠️ PARTIAL TREE: [^\r\n]*?) If the element you need is absent, [^\r\n]*query \/ max_depth\.$/gm,
        (_, prefix: string) =>
          prefix +
          (prefix.includes('max_elements node budget') && (args.max_elements ?? 0) < MAX_AX_ELEMENTS
            ? ` If the target is missing, retry with app.getAXState({max_elements: ${MAX_AX_ELEMENTS}}) or use app.getScreenshot().`
            : ' If the target is missing, use app.getScreenshot() or report the observation gap.'),
      );
      return {
        app: binding.handle,
        targetHandle: binding.handle,
        text:
          'Pinned upstream window ' +
          binding.windowId +
          ' (' +
          binding.title +
          ').\n' +
          (args.query === undefined
            ? ''
            : state.truncated === true || state.elements_complete === false
              ? 'AX text filter: partial traversal; missing rows are inconclusive.\n'
              : state.elements_complete === true
                ? 'AX text filter: complete traversal for this scope.\n'
                : 'AX text filter: traversal completeness unknown.\n') +
          text,
        ...(image ? { screenshotBytes: Array.from(Buffer.from(image.data, 'base64')) } : {}),
        snapshotId: binding.snapshot,
        capabilities: {
          paste: false,
          selectText: this.client.hasTool('select_text'),
          windowBinding: 'exact',
        },
      };
    }
    if (args.duration !== undefined)
      throw new NoDispatchError(
        'unsupported_capability: upstream adapter does not implement held input',
      );
    let tool: string;
    let payload: ObjectValue;
    switch (method) {
      case 'click': {
        if (args.key !== undefined)
          throw new NoDispatchError('unsupported_capability: modified click not mapped');
        tool = 'click';
        payload = {
          ...this.target(binding, args),
          button:
            ({ l: 'left', r: 'right', m: 'middle' } as any)[args.mouse_button] ??
            args.mouse_button ??
            'left',
          count: args.click_count ?? 1,
          delivery_mode: 'background',
        };
        break;
      }
      case 'select_text': {
        if (!this.client.hasTool('select_text'))
          throw new NoDispatchError(
            'unsupported_capability: connected Driver does not expose select_text; no substitute input sent',
          );
        if (args.element_index === undefined)
          throw new NoDispatchError('select_text requires an observed element index');
        tool = 'select_text';
        payload = {
          ...this.target(binding, args),
          text: args.text,
          ...(args.prefix === undefined ? {} : { prefix: args.prefix }),
          ...(args.suffix === undefined ? {} : { suffix: args.suffix }),
          ...(args.selection_type === undefined ? {} : { selection_type: args.selection_type }),
        };
        break;
      }
      case 'set_value':
        tool = 'set_value';
        payload = { ...this.target(binding, args), value: args.value };
        break;
      case 'type_text':
        tool = 'type_text';
        payload = {
          pid: binding.pid,
          window_id: binding.windowId,
          text: args.text,
          delivery_mode: 'background',
        };
        break;
      case 'press_key': {
        const keys = String(args.key)
          .split('+')
          .map(
            (k) =>
              (
                ({
                  super: 'cmd',
                  Control_L: 'ctrl',
                  Alt_L: 'alt',
                  Shift_L: 'shift',
                  Meta_L: 'cmd',
                }) as any
              )[k] ?? k.toLowerCase(),
          );
        tool = keys.length > 1 ? 'hotkey' : 'press_key';
        payload = {
          pid: binding.pid,
          window_id: binding.windowId,
          ...(keys.length > 1 ? { keys } : { key: keys[0] }),
          delivery_mode: 'background',
        };
        break;
      }
      case 'scroll': {
        if (args.pages !== undefined && !Number.isInteger(args.pages))
          throw new NoDispatchError('unsupported_capability: fractional-page scroll is not mapped');
        tool = 'scroll';
        payload = {
          ...this.target(binding, args),
          direction:
            ({ u: 'up', d: 'down', l: 'left', r: 'right' } as any)[args.direction] ??
            args.direction,
          by: 'page',
          amount: args.pages ?? 1,
          delivery_mode: 'background',
        };
        delete payload.capture_id;
        break;
      }
      case 'drag': {
        if (this.options.coordinatePolicy === 'deny')
          throw new NoDispatchError('Coordinate input is disabled');
        if (!binding.capture) throw new NoDispatchError('Drag requires a fresh screenshot capture');
        throw new NoDispatchError('unsupported_capability: drag capture binding is not mapped');
      }
      case 'perform_secondary_action': {
        const actions: Record<string, string> = {
          AXPress: 'press',
          AXShowMenu: 'show_menu',
          AXPick: 'pick',
          AXConfirm: 'confirm',
          AXCancel: 'cancel',
          AXOpen: 'open',
          AXShowAlternateUI: 'show_alternate_ui',
          AXShowDefaultUI: 'show_default_ui',
        };
        if (!actions[args.action])
          throw new NoDispatchError('unsupported_capability: secondary AX action is not mapped');
        tool = 'click';
        payload = {
          ...this.target(binding, args),
          action: actions[args.action],
          delivery_mode: 'background',
        };
        break;
      }
      default:
        throw new NoDispatchError('Unsupported upstream native operation: ' + method);
    }
    this.admit(context, revision);
    try {
      const { value } = await this.invoke(tool, payload, context, revision);
      if (tool === 'select_text') {
        const match = object(value.match_range),
          range = object(value.range),
          kind = args.selection_type ?? 'text';
        const location = kind === 'cursor_after' ? match.location + match.length : match.location;
        const length = kind === 'text' ? String(args.text).length : 0;
        if (
          value.verified !== true ||
          value.effect !== 'confirmed' ||
          value.pid !== binding.pid ||
          value.window_id !== binding.windowId ||
          value.element_index !== args.element_index ||
          value.selection_type !== kind ||
          !Number.isSafeInteger(match.location) ||
          match.location < 0 ||
          match.length !== String(args.text).length ||
          range.location !== location ||
          range.length !== length ||
          value.selected_text !== (kind === 'text' ? args.text : '')
        )
          throw new Error(
            'Upstream selection receipt is unverified or targets a different element; effects may be unknown; observe before retrying',
          );
      }
      context.recordNativeCall?.({
        tool,
        outcome: 'completed',
        requestedDelivery: 'background',
        actualDelivery: ['background', 'foreground'].includes(value.delivery_mode)
          ? value.delivery_mode
          : 'unknown',
        effect: 'not_independently_verified',
      });
      return value;
    } catch (error) {
      context.recordNativeCall?.({
        tool,
        outcome: error instanceof NoDispatchError ? 'refused' : 'unknown',
        requestedDelivery: 'background',
        actualDelivery: 'unknown',
      });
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
