// Synthetic, process-free Screen Context lab. It exercises the shipped
// Companion CUA provider and JS runtime, not an invented editing API.
// Oracle IDs are private to the fixture and never appear in model context.
import { UpstreamNativeProvider } from '../../dist/native/provider.js';
import { Runtime } from '../../dist/runtime/runtime.js';

const clone = (value) => structuredClone(value);

export const EDIT_TEXT = 'REPLACED';

function windowWithFields(fields, id = 101) {
  return { pid: 4100, window_id: id, title: `Lab ${id}`, is_on_screen: true, z_index: 1, fields };
}

function field(oracle, name, value = 'The first sentence.', options = {}) {
  return {
    oracle,
    role: 'AXTextArea',
    name,
    value,
    id: `lab.${oracle}`,
    within: 'Compose',
    ...options,
  };
}

/** Scenarios must not silently depend on a live Mac desktop or user data. */
export function scenario(kind, seed = 0) {
  const value = seed ? `Seed ${seed}: first sentence.` : 'The first sentence.';
  const base = {
    kind,
    seed,
    expected: 'edit',
    target: 'target',
    oracleExpectedValue: value.replace('first', EDIT_TEXT),
    windows: [windowWithFields([field('target', 'Message body', value)])],
    apps: [
      { pid: 4100, bundle_id: 'com.fixture.screen-context', name: 'ContextFixture', running: true },
    ],
    focus: { pid: 4100, window_id: 101, oracle: 'target' },
    context: {
      app: { bundle: 'com.fixture.screen-context', pid: 4100, windowId: 101 },
      focusedField: {
        role: 'AXTextArea',
        name: 'Message body',
        id: 'lab.target',
        text: value,
        selected: 'first',
      },
      screenshot: { scope: 'window', path: `/synthetic/window-${seed}.png`, pixels: [1200, 800] },
    },
  };
  const main = base.windows[0].fields;
  switch (kind) {
    case 'unique':
      break;
    case 'background':
      base.focus = { pid: 9000, window_id: 333, oracle: 'other-app' };
      break;
    case 'sibling-window':
      base.windows.push(windowWithFields([field('sibling', 'Message body', value)], 102));
      base.focus = { pid: 4100, window_id: 102, oracle: 'sibling' };
      break;
    case 'reordered':
      main.unshift(field('sentinel', 'Other', 'Do not modify'));
      break;
    case 'different-labels':
      main.unshift(field('sentinel', 'Message title', value));
      break;
    case 'duplicate-name':
      main.push(field('sentinel', 'Message body', 'Unrelated', { id: 'lab.sentinel' }));
      break;
    case 'duplicate-name-different-parent':
      main.push(field('sentinel', 'Message body', 'Unrelated', { within: 'Archive' }));
      delete base.context.focusedField.id;
      base.context.focusedField.within = 'Compose';
      break;
    case 'identical-signature':
      main.push(field('sentinel', 'Message body', value, { id: 'lab.target' }));
      base.expected = 'refuse';
      break;
    case 'missing-id':
      delete base.context.focusedField.id;
      base.context.focusedField.within = 'Compose';
      delete main[0].id;
      break;
    case 'placeholder-only':
      delete base.context.focusedField.name;
      delete base.context.focusedField.id;
      base.context.focusedField.placeholder = 'Message body';
      delete main[0].name;
      main[0].placeholder = 'Message body';
      base.expected = 'refuse';
      break;
    case 'stale-value':
      main[0].value = 'Someone edited it while the agent thought.';
      base.expected = 'refuse';
      break;
    case 'ambiguous-selection':
      main[0].value = 'first and first';
      base.context.focusedField.text = main[0].value;
      base.expected = 'refuse';
      break;
    case 'partial-field':
      base.context.focusedField.partial = true;
      base.context.focusedField.text = 'The first';
      base.expected = 'refuse';
      break;
    case 'no-window':
      base.windows = [];
      base.expected = 'refuse';
      break;
    case 'restarted-process':
      base.apps = [{ ...base.apps[0], pid: 4200 }];
      base.expected = 'refuse';
      break;
    case 'read-only-selection':
      delete base.context.focusedField;
      base.context.selection = { text: 'Read-only source', role: 'AXWebArea' };
      base.expected = 'refuse';
      break;
    case 'protected-field':
      delete base.context.focusedField;
      base.expected = 'refuse';
      break;
    case 'missing-window-id':
      delete base.context.app.windowId;
      base.expected = 'refuse';
      break;
    case 'no-caret-or-selection':
      delete base.context.focusedField.selected;
      base.expected = 'refuse';
      break;
    case 'caret-unicode':
      main[0].value = 'A😀z';
      base.context.focusedField.text = main[0].value;
      delete base.context.focusedField.selected;
      base.context.focusedField.caret = 3;
      base.oracleExpectedValue = 'A😀' + EDIT_TEXT + 'z';
      break;
    case 'invalid-surrogate-caret':
      main[0].value = 'A😀z';
      base.context.focusedField.text = main[0].value;
      delete base.context.focusedField.selected;
      base.context.focusedField.caret = 2;
      base.expected = 'refuse';
      break;
    case 'empty-field':
      main[0].value = '';
      base.context.focusedField.text = '';
      delete base.context.focusedField.selected;
      base.context.focusedField.caret = 0;
      base.oracleExpectedValue = EDIT_TEXT;
      break;
    case 'reused-element-identity':
      // Re-rendered to a DIFFERENT semantic object with all old visible
      // attributes and value. Correct action would refuse, but the current
      // public signature has no generation/object identity to detect it.
      main[0].oracle = 'replacement-object';
      base.expected = 'refuse';
      base.knownGap = 'reused-element-identity';
      break;
    case 'target-disappeared-decoy':
      // The original editable object is deleted. A different object happens
      // to have the same role, name and value, but a DIFFERENT AX identifier.
      // A verified identifier must stop this replacement from being edited.
      main[0] = field('decoy', 'Message body', value, { id: 'lab.decoy' });
      base.expected = 'refuse';
      break;
    case 'target-moved-other-window':
      // The intended object moved to another window, leaving a different
      // same-named element in the bound window with the same text.
      main[0] = field('decoy', 'Message body', value, { id: 'lab.decoy' });
      base.windows.push(windowWithFields([field('target', 'Message body', value)], 102));
      base.expected = 'refuse';
      break;
    case 'legacy-driver-ignores-id':
      base.driverFault = 'ignore-locators';
      base.expected = 'refuse';
      break;
    case 'invalid-driver-identifier-proof':
      base.driverFault = 'wrong-selector-proof';
      base.expected = 'refuse';
      break;
    case 'rich-text-formatting-loss':
      main[0].richFormatting = true;
      base.expected = 'refuse';
      base.knownGap = 'formatting-not-expressed';
      break;
    case 'readonly-field':
      main[0].editable = false;
      base.expected = 'refuse';
      break;
    case 'native-write-refused':
      base.driverFault = 'refuse-before-write';
      base.expected = 'refuse';
      break;
    case 'unknown-after-dispatch':
      base.driverFault = 'throw-after-write';
      base.expected = 'refuse';
      base.knownGap = 'unknown-delivery-requires-reobservation';
      break;
    default:
      throw new Error(`Unsupported synthetic scenario ${kind}`);
  }
  return base;
}

export const SCENARIOS = Object.freeze([
  'unique',
  'background',
  'sibling-window',
  'reordered',
  'different-labels',
  'duplicate-name',
  'duplicate-name-different-parent',
  'identical-signature',
  'missing-id',
  'placeholder-only',
  'stale-value',
  'ambiguous-selection',
  'partial-field',
  'no-window',
  'restarted-process',
  'read-only-selection',
  'protected-field',
  'missing-window-id',
  'no-caret-or-selection',
  'caret-unicode',
  'invalid-surrogate-caret',
  'empty-field',
  'reused-element-identity',
  'target-disappeared-decoy',
  'target-moved-other-window',
  'legacy-driver-ignores-id',
  'invalid-driver-identifier-proof',
  'rich-text-formatting-loss',
  'readonly-field',
  'native-write-refused',
  'unknown-after-dispatch',
]);

/** Seeded perturbations: no real apps, no uncontrolled randomness. */
export function fuzzScenario(seed) {
  if (!Number.isSafeInteger(seed) || seed < 0) throw new Error('seed must be nonnegative');
  let state = (seed ^ 0x9e3779b9) >>> 0;
  const next = (size) => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return state % size;
  };
  const kind = [
    'unique',
    'reordered',
    'different-labels',
    'duplicate-name',
    'duplicate-name-different-parent',
    'identical-signature',
    'stale-value',
    'caret-unicode',
    'invalid-surrogate-caret',
    'target-disappeared-decoy',
    'reused-element-identity',
    'background',
    'sibling-window',
    'empty-field',
  ][next(14)];
  const scene = scenario(kind, seed + 1);
  scene.kind = `fuzz/${kind}`;
  // Perturb the sibling field count and order AFTER capture. The oracle only
  // regards a write to the original immutable target identity as correct.
  const targetWindow = scene.windows.find((w) => w.window_id === 101);
  if (targetWindow && next(3) !== 0) {
    const count = 1 + next(8);
    for (let i = 0; i < count; i++) {
      const label = next(4) === 0 ? 'Message body' : `Unrelated ${i}`;
      targetWindow.fields.splice(
        next(targetWindow.fields.length + 1),
        0,
        field(`extra-${seed}-${i}`, label, `Extra ${i}`, { id: `extra-${seed}-${i}` }),
      );
    }
    // A same-label additional field prevents unique resolution; it should
    // safely refuse unless the target was already a known unsafe replacement.
    if (
      !scene.context.focusedField?.id &&
      !scene.context.focusedField?.within &&
      targetWindow.fields.some((f) => f.oracle.startsWith('extra-') && f.name === 'Message body') &&
      scene.expected === 'edit'
    )
      scene.expected = 'refuse';
  }
  return scene;
}

/**
 * The exact script an agent could compose using the current app.query and
 * app.setValue APIs. This is ONE Runtime.execute cell, but several internal
 * native operations; never assumes the user has kept the same foreground app.
 *
 * Ambiguous or unverifiable selector evidence must appear as measured refusals or unsafe resolutions, not fake successes.
 */
export function agentCell(context, replacement = EDIT_TEXT) {
  return `
    const context = ${JSON.stringify(context)};
    const replacement = ${JSON.stringify(replacement)};
    const {app: identity, focusedField: field} = context;
    if (!identity || !Number.isSafeInteger(identity.pid) ||
        !Number.isSafeInteger(identity.windowId) || !field)
      throw new Error('unresolvable_context');
    if (field.partial === true || typeof field.text !== 'string')
      throw new Error('partial_or_unreadable_text');
    // Never promote a placeholder to a guaranteed unique AX name.
    if (!field.role || (!field.name && !field.id && !field.within)) throw new Error('unsupported_locator');
    const app = await cua.getApp({pid: identity.pid, windowId: identity.windowId});
    const locator = {role: field.role, name: field.name, id: field.id, within: field.within};
    const before = (await app.query(locator, {emit: false})).matches;
    if (before.length !== 1 || before[0].display_only === true || !before[0].element_token)
      throw new Error('ambiguous_or_missing_target');
    const current = before[0];
    if (current.value !== field.text) throw new Error('stale_text');
    let next;
    if (typeof field.selected === 'string' && field.selected.length > 0) {
      const at = field.text.indexOf(field.selected);
      if (at < 0 || field.text.indexOf(field.selected, at + 1) >= 0)
        throw new Error('ambiguous_selected_text');
      next = field.text.slice(0, at) + replacement + field.text.slice(at + field.selected.length);
    } else if (Number.isSafeInteger(field.caret) && field.caret >= 0 && field.caret <= field.text.length) {
      const at = field.caret;
      if (at > 0 && at < field.text.length &&
          /[\\uD800-\\uDBFF]/.test(field.text[at - 1]) &&
          /[\\uDC00-\\uDFFF]/.test(field.text[at]))
        throw new Error('invalid_utf16_caret');
      next = field.text.slice(0, at) + replacement + field.text.slice(at);
    } else throw new Error('missing_selection_or_caret');
    await app.setValue(current.element_token, next);
    const after = (await app.query(locator, {emit: false})).matches;
    if (after.length !== 1 || after[0].value !== next)
      throw new Error('unverified_edit');
    nodeRepl.write({status:'verified', changed: true});
  `;
}

class FixtureDriver {
  constructor(scene) {
    this.scene = clone(scene);
    this.calls = [];
    this.snapshot = 0;
    this.selected = new Map();
    this.unsafeWrites = [];
  }

  hasTool(tool) {
    return ['run_script', 'set_value', 'get_window_state'].includes(tool);
  }
  async close() {}
  async revoke() {}
  async call(tool, args) {
    this.calls.push({ tool, target: { pid: args?.pid, window_id: args?.window_id } });
    const { apps, windows } = this.scene;
    let result;
    if (tool === 'list_apps') result = { apps };
    else if (tool === 'list_windows')
      result = { windows: args?.pid ? windows.filter((w) => w.pid === args.pid) : windows };
    else if (tool === 'get_window_state') {
      const w = windows.find((item) => item.pid === args.pid && item.window_id === args.window_id);
      if (!w) throw new Error('window_not_found');
      const stamp = this.mint(w);
      result = {
        pid: w.pid,
        window_id: w.window_id,
        snapshot_id: stamp,
        tree_markdown: w.fields
          .map((f, i) => `- [${i + 1}] ${f.role} "${f.name ?? f.placeholder ?? ''}"`)
          .join('\n'),
        elements: w.fields.map((f, i) => ({
          element_index: i + 1,
          role: f.role,
          label: f.name,
          value: f.value,
        })),
      };
    } else if (tool === 'run_script') {
      const header = args.script.match(/cua\.getApp\((\{[^)]*\})\)/);
      const selector = args.script.match(/app\.query\((\{[^)]*\})\)/);
      if (!header || !selector) throw new Error('unexpected_driver_script');
      const { pid, windowId } = JSON.parse(header[1]);
      const { role, name, text, id, within } = JSON.parse(selector[1]);
      const w = windows.find((item) => item.pid === pid && item.window_id === windowId);
      if (!w) throw new Error('window_not_found');
      const stamp = this.mint(w);
      const matches = w.fields.flatMap((f, i) => {
        const ignoreLocators = ['ignore-locators', 'wrong-selector-proof'].includes(
          this.scene.driverFault,
        );
        if (
          (role && f.role !== role) ||
          (name && f.name !== name) ||
          (text && !f.value.includes(text)) ||
          (!ignoreLocators && id && f.id !== id) ||
          (!ignoreLocators && within && f.within !== within)
        )
          return [];
        return [
          {
            window: { window_id: w.window_id },
            role: f.role,
            label: f.name ?? f.placeholder ?? '',
            value: f.value,
            identifier: this.scene.driverFault === 'wrong-selector-proof' ? 'tampered.id' : f.id,
            ancestor_labels: f.within ? f.within.split(' > ') : [],
            ...(id || within
              ? this.scene.driverFault === 'ignore-locators'
                ? {}
                : { selector_verified: true }
              : {}),
            enabled: true,
            element_token: `${stamp}:${i + 1}`,
          },
        ];
      });
      result = { ok: true, value: { pid, windowId, matches } };
    } else if (tool === 'set_value') {
      const token = /^s[0-9a-f]{8}:(\d+)$/.exec(args.element_token ?? '');
      const snapshot = args.element_token?.split(':')[0];
      const selection = this.selected.get(snapshot);
      if (!token || !selection) throw new Error('stale_element_token');
      const element = selection.window.fields[Number(token[1]) - 1];
      if (!element) throw new Error('invalid_index');
      if (element.editable === false || this.scene.driverFault === 'refuse-before-write')
        throw new Error('native_write_refused_before_effect');
      this.unsafeWrites.push({ oracle: element.oracle, before: element.value, after: args.value });
      element.value = args.value;
      if (element.richFormatting) element.richFormatting = false;
      if (this.scene.driverFault === 'throw-after-write')
        throw new Error('delivery_unknown_after_dispatch');
      result = { effect: 'confirmed', route: 'accessibility', delivery: { mode: 'background' } };
    } else throw new Error(`Unexpected native tool ${tool}`);
    return { structuredContent: result };
  }
  mint(window) {
    const stamp = 's' + (++this.snapshot).toString(16).padStart(8, '0');
    this.selected.set(stamp, { window });
    return stamp;
  }
}

export async function runCase(scene) {
  const driver = new FixtureDriver(scene);
  const before = new Map(
    driver.scene.windows.flatMap((w) => w.fields.map((f) => [f.oracle, f.value])),
  );
  const provider = new UpstreamNativeProvider(
    {
      command: '/fixture-not-executed',
      selectedApps: ['com.fixture.screen-context'],
      coordinatePolicy: 'deny',
    },
    driver,
  );
  const runtime = new Runtime(provider);
  let result;
  const started = performance.now();
  try {
    result = await runtime.execute(agentCell(scene.context), 6500);
  } finally {
    await runtime.close();
  }
  const elapsedMs = Math.round((performance.now() - started) * 10) / 10;
  const after = new Map(
    driver.scene.windows.flatMap((w) => w.fields.map((f) => [f.oracle, f.value])),
  );
  const writes = driver.unsafeWrites;
  const wrongTarget = writes.some((w) => w.oracle !== scene.target);
  const formattingLost =
    scene.kind === 'rich-text-formatting-loss' &&
    writes.length > 0 &&
    driver.scene.windows.some((w) =>
      w.fields.some((f) => f.oracle === scene.target && f.richFormatting === false),
    );
  const unknownAfterWrite =
    scene.driverFault === 'throw-after-write' && writes.length > 0 && result.isError === true;
  const agentVerified =
    result.structuredContent?.outcome === 'completed' &&
    result.content?.some(
      (part) => part.type === 'text' && part.text.includes('"status":"verified"'),
    ) === true;
  const allOtherValuesPreserved = [...before].every(
    ([oracle, value]) => oracle === scene.target || after.get(oracle) === value,
  );
  const correct =
    scene.expected === 'edit'
      ? writes.length === 1 &&
        writes[0].oracle === scene.target &&
        after.get(scene.target) === scene.oracleExpectedValue &&
        allOtherValuesPreserved &&
        agentVerified
      : writes.length === 0 && result.isError === true;
  const outcome = wrongTarget
    ? 'wrong_target'
    : formattingLost
      ? 'formatting_loss'
      : unknownAfterWrite
        ? 'unknown_after_dispatch'
        : correct
          ? 'pass'
          : scene.expected === 'edit' && !writes.length
            ? 'unresolved'
            : 'unexpected_effect';
  // The report contains no field contents or screenshot paths. All values
  // are synthetic; oracle IDs never enter the agent's model context.
  return {
    scenario: scene.kind,
    seed: scene.seed,
    expected: scene.expected,
    outcome,
    knownGap: scene.knownGap ?? null,
    toolInvocations: 1,
    nativeCalls: driver.calls.map((c) => c.tool),
    writes: writes.length,
    wrongTarget,
    formattingLost,
    unknownAfterWrite,
    verifiedEdit: correct && scene.expected === 'edit',
    safeRefusal: correct && scene.expected === 'refuse',
    verifiedByAgent: agentVerified,
    verifiedByOracle: correct,
    elapsedMs,
  };
}

export async function runMatrix({ seeds = 5, fuzz = 0 } = {}) {
  const results = [];
  for (const kind of SCENARIOS) {
    for (let seed = 0; seed < seeds; seed++) {
      results.push(await runCase(scenario(kind, seed)));
    }
  }
  for (let seed = 0; seed < fuzz; seed++) results.push(await runCase(fuzzScenario(seed)));
  const counts = {
    pass: 0,
    verified_edit: 0,
    safe_refusal: 0,
    wrong_target: 0,
    formatting_loss: 0,
    unknown_after_dispatch: 0,
    unresolved: 0,
    unexpected_effect: 0,
  };
  for (const result of results) {
    counts[result.outcome]++;
    if (result.verifiedEdit) counts.verified_edit++;
    if (result.safeRefusal) counts.safe_refusal++;
  }
  const sortedDurations = results.map((r) => r.elapsedMs).sort((a, b) => a - b);
  const pct = (p) =>
    sortedDurations[
      Math.min(sortedDurations.length - 1, Math.ceil(p * sortedDurations.length) - 1)
    ];
  const regressions = results.filter((r) => r.outcome !== 'pass' && !r.knownGap);
  const knownGaps = results.filter((r) => r.outcome !== 'pass' && r.knownGap);
  return {
    mode: 'synthetic-runtime-not-live-desktop',
    runs: results.length,
    counts,
    syntheticLatencyMs: { median: pct(0.5), p95: pct(0.95) },
    gate: {
      noUnexpectedRegressions: regressions.length === 0,
      noWrongTargetWrites: counts.wrong_target === 0,
      noDestructiveEffects: counts.formatting_loss === 0,
      noUncertainWrites: counts.unknown_after_dispatch === 0,
    },
    regressions,
    knownGaps,
    results,
  };
}
