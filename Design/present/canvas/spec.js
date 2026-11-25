// Statements and the spec they're checked against. No DOM: the renderer, the viewer and
// check.mjs (node) all import this file.
//
//   raw statement ──parseStatement──► { name, args: [{ name, value: { type, value } }] }
//                 ──validate(spec)──► { call: { name, args: { key: plain value } }, issues, skip }
//
// parseStatement is a line-for-line port of Sources/OkoActions/OkoActionParser.swift, so a
// statement parses here exactly as it does in Oko. fixtures/statements.json pins that down from
// both sides (check.mjs here, OkoCanvasFixtureTests in Swift).

const isIdentStart = (c) => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c === '_';
const isDigit = (c) => c >= '0' && c <= '9';
const isIdentContinue = (c) => isIdentStart(c) || isDigit(c);

class Cursor {
  constructor(text) {
    this.s = Array.from(text); // Unicode scalars, as in Swift
    this.i = 0;
    this.line = 1;
  }
  get atEnd() { return this.i >= this.s.length; }
  get cur() { return this.atEnd ? undefined : this.s[this.i]; }
  peek(n) { return this.s[this.i + n]; }
  clone() { const c = new Cursor(''); c.s = this.s; c.i = this.i; c.line = this.line; return c; }
  restore(c) { this.i = c.i; this.line = c.line; }
  get atLineEndOrComment() {
    const c = this.cur;
    if (c === undefined) return true;
    if (c === '\n' || c === '\r') return true;
    return c === '/' && this.peek(1) === '/';
  }
  skipInlineWhitespace() { while (this.cur === ' ' || this.cur === '\t' || this.cur === '\r') this.i++; }
  skipWhitespaceAndComments() {
    for (;;) {
      const c = this.cur;
      if (c === ' ' || c === '\t' || c === '\r') this.i++;
      else if (c === '\n') { this.i++; this.line++; }
      else if (c === '/' && this.peek(1) === '/') { this.i += 2; while (this.cur !== undefined && this.cur !== '\n') this.i++; }
      else break;
    }
  }
  consume(ch) {
    if (this.cur !== ch) return false;
    this.i++;
    if (ch === '\n') this.line++;
    return true;
  }
  readIdentifier() {
    if (this.cur === undefined || !isIdentStart(this.cur)) return null;
    const start = this.i++;
    while (this.cur !== undefined && isIdentContinue(this.cur)) this.i++;
    return this.s.slice(start, this.i).join('');
  }
  readValue() {
    const c = this.cur;
    if (c === undefined) return null;
    if (c === '"') {
      if (this.peek(1) === '"' && this.peek(2) === '"') {
        const t = this.readTriple();
        return t === null ? null : { type: 'string', value: t };
      }
      const t = this.readString();
      return t === null ? null : { type: 'string', value: t };
    }
    if (c === '[') return this.readArray();
    if (c === '-' || isDigit(c)) return this.readNumber();
    if (isIdentStart(c)) {
      const saved = this.i;
      const ident = this.readIdentifier();
      if (ident === 'true') return { type: 'bool', value: true };
      if (ident === 'false') return { type: 'bool', value: false };
      this.i = saved;
      return null;
    }
    return null;
  }
  readArray() {
    if (!this.consume('[')) return null;
    this.skipWhitespaceAndComments();
    if (this.consume(']')) return { type: 'stringArray', value: [] };
    if (this.cur === '-' || isDigit(this.cur ?? '')) {
      const numbers = [];
      for (;;) {
        this.skipWhitespaceAndComments();
        const v = this.readNumber();
        if (!v) return null;
        numbers.push(v.value);
        this.skipWhitespaceAndComments();
        if (this.consume(']')) return { type: 'numberArray', value: numbers };
        if (!this.consume(',')) return null;
        this.skipWhitespaceAndComments();
        if (this.consume(']')) return { type: 'numberArray', value: numbers };
      }
    }
    const items = [];
    for (;;) {
      this.skipWhitespaceAndComments();
      const item = (this.cur === '"' && this.peek(1) === '"' && this.peek(2) === '"') ? this.readTriple() : this.readString();
      if (item === null) return null;
      items.push(item);
      this.skipWhitespaceAndComments();
      if (this.consume(']')) return { type: 'stringArray', value: items };
      if (!this.consume(',')) return null;
      this.skipWhitespaceAndComments();
      if (this.consume(']')) return { type: 'stringArray', value: items };
    }
  }
  readTriple() {
    if (!(this.cur === '"' && this.peek(1) === '"' && this.peek(2) === '"')) return null;
    this.i += 3;
    if (this.cur === '\r' && this.peek(1) === '\n') { this.i += 2; this.line++; }
    else if (this.cur === '\n') { this.i++; this.line++; }
    const out = [];
    while (this.cur !== undefined) {
      const c = this.cur;
      if (c === '"' && this.peek(1) === '"' && this.peek(2) === '"') {
        this.i += 3;
        if (out[out.length - 1] === '\n') {
          out.pop();
          if (out[out.length - 1] === '\r') out.pop();
        }
        return out.join('');
      }
      this.i++;
      if (c === '\n') this.line++;
      out.push(c);
    }
    return null;
  }
  readString() {
    if (!this.consume('"')) return null;
    let out = '';
    while (this.cur !== undefined) {
      const c = this.cur;
      if (c === '\n') return null;
      this.i++;
      if (c === '"') return out;
      if (c === '\\') {
        const e = this.cur;
        if (e === undefined) return null;
        this.i++;
        out += e === 'n' ? '\n' : e === 't' ? '\t' : e; // \" and \\ map to themselves, as does any other escape
      } else {
        out += c;
      }
    }
    return null;
  }
  get isTripleQuoteStart() {
    return this.cur === '"' && this.peek(1) === '"' && this.peek(2) === '"';
  }
  looksLikeStatementStart() {
    const saved = this.clone();
    const ident = saved.readIdentifier();
    if (!ident) return false;
    saved.skipInlineWhitespace();
    return saved.cur === '(';
  }
  readNumber() {
    const start = this.i;
    if (this.cur === '-') this.i++;
    const digitsStart = this.i;
    while (this.cur !== undefined && isDigit(this.cur)) this.i++;
    if (this.i === digitsStart) { this.i = start; return null; }
    let isFloat = false;
    if (this.cur === '.') {
      isFloat = true;
      this.i++;
      const fracStart = this.i;
      while (this.cur !== undefined && isDigit(this.cur)) this.i++;
      if (this.i === fracStart) { this.i = start; return null; }
    }
    const text = this.s.slice(start, this.i).join('');
    const value = Number(text);
    if (!Number.isFinite(value)) return null;
    return { type: isFloat ? 'number' : 'integer', value };
  }
}

function parseAction(cur) {
  const startLine = cur.line;
  const name = cur.readIdentifier();
  if (!name) return { error: { line: startLine, reason: 'Expected function name' } };
  cur.skipInlineWhitespace();
  if (!cur.consume('(')) return { error: { line: cur.line, reason: `Expected '(' after ${name}` } };
  const args = [];
  cur.skipWhitespaceAndComments();
  if (!cur.consume(')')) {
    for (;;) {
      cur.skipWhitespaceAndComments();
      const saved = cur.clone();
      let argName = null;
      const ident = cur.readIdentifier();
      if (ident !== null) {
        cur.skipInlineWhitespace();
        if (cur.consume(':')) { argName = ident; cur.skipWhitespaceAndComments(); }
        else cur.restore(saved);
      }
      const wasTriple = cur.isTripleQuoteStart;
      const value = cur.readValue();
      if (!value) return { error: { line: cur.line, reason: 'Invalid argument value' } };
      args.push({ name: argName, value });
      const afterValue = cur.clone();
      cur.skipWhitespaceAndComments();
      if (cur.consume(')')) break;
      if (wasTriple && (cur.atEnd || (cur.line > afterValue.line && cur.looksLikeStatementStart()))) {
        cur.restore(afterValue);
        break;
      }
      if (!cur.consume(',')) return { error: { line: cur.line, reason: "Expected ',' or ')'" } };
      cur.skipWhitespaceAndComments();
      if (cur.consume(')')) break;
    }
  }
  cur.skipInlineWhitespace();
  cur.consume(';');
  cur.skipInlineWhitespace();
  if (!cur.atEnd && !cur.atLineEndOrComment) return { error: { line: cur.line, reason: 'Unexpected trailing characters' } };
  return { action: { name, args } };
}

/** Every statement in a block body, or the first syntax error. */
export function parseBlock(body) {
  const cur = new Cursor(body);
  const actions = [];
  for (;;) {
    cur.skipWhitespaceAndComments();
    if (cur.atEnd) break;
    const r = parseAction(cur);
    if (r.error) return { error: r.error, actions };
    actions.push(r.action);
  }
  if (!actions.length) return { error: { line: 1, reason: 'Empty block' }, actions };
  return { actions };
}

/** One statement, as the runner records it. */
export function parseStatement(raw) {
  const r = parseBlock(raw);
  if (r.error) return { error: r.error };
  if (r.actions.length !== 1) return { error: { line: 1, reason: 'Expected one statement' } };
  return { action: r.actions[0] };
}

/**
 * Parses an in-flight (incomplete) statement whose final string or triple-quoted argument is
 * still streaming. Matches OkoActionParser.parsePartial(_:) in Swift.
 */
export function parsePartialStatement(raw) {
  const complete = parseStatement(raw);
  if (!complete.error) return { partial: null, complete: true };

  const cur = new Cursor(raw);
  cur.skipWhitespaceAndComments();
  const name = cur.readIdentifier();
  if (!name) return { partial: null, complete: false };
  cur.skipInlineWhitespace();
  if (!cur.consume('(')) return { partial: null, complete: false };

  const args = [];
  for (;;) {
    cur.skipWhitespaceAndComments();
    if (cur.atEnd) return { partial: null, complete: false };
    if (cur.consume(')')) return { partial: null, complete: true };

    const saved = cur.clone();
    let argName = null;
    const ident = cur.readIdentifier();
    if (ident !== null) {
      cur.skipInlineWhitespace();
      if (cur.consume(':')) { argName = ident; cur.skipWhitespaceAndComments(); }
      else cur.restore(saved);
    }
    if (cur.atEnd) return { partial: null, complete: false };

    const beforeVal = cur.clone();
    const val = cur.readValue();
    if (val) {
      args.push({ name: argName, value: val });
      cur.skipWhitespaceAndComments();
      if (cur.atEnd) return { partial: { name, args, incompleteArg: null }, complete: false };
      if (cur.consume(')')) return { partial: null, complete: true };
      if (!cur.consume(',')) return { partial: null, complete: false };
      continue;
    }

    // Check for an unterminated string or triple-quoted string at EOF.
    cur.restore(beforeVal);
    if (cur.cur === '"') {
      let partialText = '';
      if (cur.peek(1) === '"' && cur.peek(2) === '"') {
        cur.i += 3;
        if (cur.cur === '\r' && cur.peek(1) === '\n') cur.i += 2;
        else if (cur.cur === '\n') cur.i += 1;
        partialText = cur.s.slice(cur.i).join('');
      } else {
        cur.i += 1;
        while (!cur.atEnd) {
          const c = cur.cur;
          cur.i++;
          if (c === '\\') {
            if (cur.atEnd) break;
            const e = cur.cur;
            cur.i++;
            partialText += e === 'n' ? '\n' : e === 't' ? '\t' : e;
          } else {
            partialText += c;
          }
        }
      }
      args.push({ name: argName, value: { type: 'string', value: partialText } });
      return { partial: { name, args, incompleteArg: argName }, complete: false };
    }
    return { partial: null, complete: false };
  }
}

/**
 * Strips trailing unclosed <style> blocks and incomplete opening tags (<...) from a streaming
 * HTML fragment so progressive rendering never flashes raw CSS or half-written markup.
 */
export function safeStreamingHtmlPrefix(html) {
  let text = String(html || '');
  const lower = text.toLowerCase();
  const lastStyleOpen = lower.lastIndexOf('<style');
  if (lastStyleOpen >= 0) {
    const lastStyleClose = lower.indexOf('</style>', lastStyleOpen);
    if (lastStyleClose < 0) text = text.slice(0, lastStyleOpen);
  }
  const lastLt = text.lastIndexOf('<');
  const lastGt = text.lastIndexOf('>');
  if (lastLt > lastGt) text = text.slice(0, lastLt);
  return text.trim();
}

/** The statements of every ```oko block in a piece of Markdown, such as a format file's examples. */
export function okoBlocks(markdown) {
  const blocks = [];
  const re = /^( {0,3})(`{3,}|~{3,})oko[ \t]*\n([\s\S]*?)\n\1?\2[ \t]*$/gm;
  for (const m of markdown.matchAll(re)) blocks.push(m[3]);
  return blocks;
}

// ── Names ─────────────────────────────────────────────────────────────────

const ID = /^[A-Za-z][A-Za-z0-9_-]*$/;

/** "db.orders:user_id" → { canvas: "db", part: "orders", inside: "user_id" } */
export function parseName(text) {
  if (typeof text !== 'string') return null;
  const colon = text.indexOf(':');
  const head = colon < 0 ? text : text.slice(0, colon);
  const inside = colon < 0 ? null : text.slice(colon + 1).trim();
  const dot = head.indexOf('.');
  if (dot < 0) return null;
  const canvas = head.slice(0, dot).trim();
  const part = head.slice(dot + 1).trim();
  if (!ID.test(canvas) || !ID.test(part)) return null;
  if (inside !== null && !inside) return null;
  return { canvas, part, inside };
}

// ── Checking against the spec ───────────────────────────────────────────────

function checkType(argSpec, v, spec, issues, key) {
  const t = argSpec.type;
  const bad = (what) => { issues.push({ level: 'ignored', message: `${key}: ${what}` }); return undefined; };
  switch (t) {
    case 'number':
      if (v.type !== 'integer' && v.type !== 'number') return bad('expected a number');
      if (argSpec.min !== undefined && v.value < argSpec.min) { issues.push({ level: 'adjusted', message: `${key}: ${v.value} is below ${argSpec.min}` }); return argSpec.min; }
      if (argSpec.max !== undefined && v.value > argSpec.max) { issues.push({ level: 'adjusted', message: `${key}: ${v.value} is above ${argSpec.max}` }); return argSpec.max; }
      return v.value;
    case 'bool':
      return v.type === 'bool' ? v.value : bad('expected true or false');
    case 'numbers':
      if (v.type === 'numberArray') return v.value;
      if (v.type === 'stringArray' && v.value.length === 0) return [];
      return bad('expected a list of numbers');
    case 'strings':
      return v.type === 'stringArray' ? v.value : bad('expected a list of strings');
    case 'end':
      if (v.type === 'numberArray') return v.value.length === 2 ? v.value : bad('a point is [x, y]');
      if (v.type === 'string') return parseName(v.value) ? v.value : bad(`"${v.value}" isn't a name like canvas.part`);
      return bad('expected [x, y] or a name');
    case 'id':
    case 'canvas':
      if (v.type !== 'string') return bad('expected an id in quotes');
      return ID.test(v.value) ? v.value : bad(`"${v.value}" isn't an id (letters, digits, - and _)`);
    case 'surface':
      if (v.type !== 'string') return bad('expected a canvas id or a chart name');
      return (ID.test(v.value) || parseName(v.value)) ? v.value : bad(`"${v.value}" isn't a canvas id or a chart name`);
    case 'target':
      if (v.type !== 'string' || (!ID.test(v.value) && !parseName(v.value))) return bad('expected canvas, canvas.part, or canvas.part:#id');
      return v.value;
    case 'name':
      if (v.type !== 'string') return bad('expected a name in quotes');
      return parseName(v.value) ? v.value : bad(`"${v.value}" isn't a name like canvas.part`);
    case 'class': {
      if (v.type !== 'string') return bad('expected class names in quotes');
      const allowed = new Set((argSpec.classes || Object.keys(spec.classes)).flatMap((g) => spec.classes[g] || []));
      const kept = [];
      for (const c of v.value.split(/\s+/).filter(Boolean)) {
        if (allowed.has(c)) kept.push(c);
        else issues.push({ level: 'ignored', message: `class "${c}" doesn't exist here` });
      }
      return kept;
    }
    default: // string, markdown, html
      if (v.type !== 'string') return bad('expected text in quotes');
      if (argSpec.values && !argSpec.values.includes(v.value)) return bad(`"${v.value}" isn't one of ${argSpec.values.join(', ')}`);
      return v.value;
  }
}

/** Maps an eval arm name like "html+skill" to its base spec format ("html"). */
export function baseFormat(format = 'canvas') {
  return typeof format === 'string' && format ? format.split('+')[0] : 'canvas';
}

/**
 * Checks one parsed statement against spec.json for a format.
 * Returns the call with plain values, the issues found, and whether Oko would skip it.
 */
export function validate(action, spec, format = 'canvas', options = {}) {
  const fmt = baseFormat(format);
  const issues = [];
  const fn = spec.functions[action.name];
  if (!fn) {
    const renamed = spec.renamed?.[action.name];
    issues.push({ level: 'skipped', message: renamed ? `${action.name}() is now ${renamed}()` : `${action.name}() doesn't exist` });
    return { call: null, issues, skip: true };
  }
  if (fn.formats && !fn.formats.includes(fmt)) {
    issues.push({ level: 'skipped', message: `${action.name}() isn't part of the ${fmt} format` });
    return { call: null, issues, skip: true };
  }
  const args = {};
  const positional = Object.entries(fn.args).filter(([, a]) => a.positional).map(([k]) => k);
  let position = 0;
  for (const arg of action.args) {
    let key = arg.name;
    if (key === null) {
      key = positional[position++];
      if (!key) {
        issues.push({ level: 'skipped', message: 'an argument has no name (write name: value)' });
        return { call: null, issues, skip: true };
      }
    }
    const argSpec = fn.args[key];
    if (!argSpec) { issues.push({ level: 'ignored', message: `${key}: no such argument` }); continue; }
    if (key in args) { issues.push({ level: 'ignored', message: `${key}: given twice` }); continue; }
    const value = checkType(argSpec, arg.value, spec, issues, key);
    if (value !== undefined) args[key] = value;
  }
  const isUpdate = !!options.isUpdate;
  if (!isUpdate) {
    for (const group of fn.together || []) {
      const present = group.filter((k) => k in args);
      if (present.length && present.length < group.length) {
        issues.push({ level: 'ignored', message: `${group.join(' and ')} go together` });
        for (const k of present) delete args[k];
      }
    }
    const missing = Object.entries(fn.args).filter(([k, a]) => a.required && !(k in args)).map(([k]) => k);
    if (missing.length) {
      issues.push({ level: 'skipped', message: `missing ${missing.join(', ')}` });
      return { call: null, issues, skip: true };
    }
    if (fn.oneOf && !fn.oneOf.some((g) => g.every((k) => k in args))) {
      issues.push({ level: 'skipped', message: `needs ${fn.oneOf.map((g) => g.join(' + ')).join(', or ')}` });
      return { call: null, issues, skip: true };
    }
    for (const [k, a] of Object.entries(fn.args)) if (a.default !== undefined && !(k in args)) args[k] = a.default;
  }
  if (action.name === 'image') {
    if (args.aspect !== undefined) {
      const trimmed = String(args.aspect).trim();
      if (!/^\d+(?:\.\d+)?\s*\/\s*\d+(?:\.\d+)?$/.test(trimmed)) {
        issues.push({ level: 'ignored', message: `aspect: expected ratio like "16/9"` });
        delete args.aspect;
      } else {
        args.aspect = trimmed;
      }
    }
    if (args.crop !== undefined) {
      const c = args.crop;
      const valid = Array.isArray(c) && c.length === 4 && c.every((v) => Number.isFinite(v))
        && c[0] >= 0 && c[1] >= 0 && c[0] < 1 && c[1] < 1
        && c[2] > 0 && c[3] > 0 && c[0] + c[2] <= 1.0001 && c[1] + c[3] <= 1.0001;
      if (!valid) {
        issues.push({ level: 'ignored', message: 'crop: expected [x, y, w, h] normalized in 0..1' });
        delete args.crop;
      }
    }
  }
  return { call: { name: action.name, role: fn.role, args }, issues, skip: false };
}

/** Parses and checks a raw statement in one step. */
export function check(raw, spec, format, options) {
  const parsed = parseStatement(raw);
  if (parsed.error) return { call: null, issues: [{ level: 'skipped', message: `syntax: ${parsed.error.reason} (line ${parsed.error.line})` }], skip: true };
  return validate(parsed.action, spec, format, options);
}

/** The function names a format offers, for Oko's host_actions list. */
export function functionNames(spec, format) {
  const fmt = baseFormat(format);
  return Object.entries(spec.functions).filter(([, f]) => !f.formats || f.formats.includes(fmt)).map(([k]) => k);
}
