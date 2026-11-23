// Small mock screens the ideas draw over. Each scene paints itself and returns the rects
// (CSS px) a mark can aim at, so ideas never hard-code pixel positions.
//
//   settings(ctx, env, { main: 'privacy', cards, scrollY, activeRow, toggles })
//     → { rows[], row(name), cards[{ rect, title, control }], mainClip }
//   doc(ctx, env)       → { phrase(line, text) → { x, y, w, h, baseline } }
//   editor(ctx, env)    → { lines(i0, i1) → rect, token(line, text) → rect }
//   desktop(ctx, env, { gaze: [x, y] | (tiles) => [x, y] }) → { notch, tiles[] }
//   notch(ctx, env, { gaze })   → notch rect, eyes included (for drawing over other scenes)
//   searchField(ctx, env, { text, caret }) → { field, textX }

const fontUI = (px, weight = 400) => `${weight} ${px}px Geist, system-ui, sans-serif`;
const fontMono = (px, weight = 400) => `${weight} ${px}px "Geist Mono", ui-monospace, monospace`;

function colors(env) {
  return env.dark
    ? { desk: '#0c0d10', window: '#18191d', side: '#131417', line: 'rgba(255,255,255,0.07)', card: '#1e1f24', text: 'rgba(244,243,238,0.86)', muted: 'rgba(244,243,238,0.45)', active: 'rgba(255,255,255,0.08)', off: '#3a3b41', knob: '#d9d8d4', button: '#2b2c31' }
    : { desk: '#e6e5e1', window: '#ffffff', side: '#f2f1ed', line: 'rgba(0,0,0,0.08)', card: '#f6f5f2', text: '#1b1c20', muted: '#75757a', active: 'rgba(0,0,0,0.07)', off: '#d6d5d1', knob: '#ffffff', button: '#e9e8e4' };
}

function titlebar(ctx, x, y, u) {
  ['#ff5f57', '#febc2e', '#28c840'].forEach((c, i) => {
    ctx.fillStyle = c;
    ctx.beginPath();
    ctx.arc(x + 10 * u + i * 10 * u, y + 10 * u, 3.1 * u, 0, Math.PI * 2);
    ctx.fill();
  });
}

const SIDEBAR = ['General', 'Appearance', 'Privacy & Security', 'Sound', 'Keyboard', 'Displays'];

export const PRIVACY_CARDS = [
  { title: 'Oko', sub: 'Screen & system audio recording', control: 'toggle' },
  { title: 'Accessibility', sub: 'Quick actions', control: 'button', button: 'Open…' },
  { title: 'Full Disk Access', sub: 'Not needed', control: 'toggle' },
];
const GENERAL_CARDS = [
  { title: 'About', sub: 'MacBook Pro', control: 'chevron' },
  { title: 'Software Update', sub: 'Up to date', control: 'chevron' },
  { title: 'AirDrop & Handoff', sub: 'Contacts only', control: 'chevron' },
];

export function settings(ctx, env, { main = 'privacy', cards, scrollY = 0, toggles = {} } = {}) {
  const { W, H, u } = env;
  const c = colors(env);
  const list = cards || (main === 'privacy' ? PRIVACY_CARDS : GENERAL_CARDS);
  const activeRow = main === 'privacy' ? 2 : 0;
  ctx.fillStyle = c.desk;
  ctx.fillRect(0, 0, W, H);

  const win = { x: 12 * u, y: 12 * u, w: W - 24 * u, h: H - 24 * u };
  ctx.save();
  ctx.shadowColor = env.dark ? 'rgba(0,0,0,0.5)' : 'rgba(0,0,0,0.12)';
  ctx.shadowBlur = 18 * u;
  ctx.fillStyle = c.window;
  ctx.beginPath();
  ctx.roundRect(win.x, win.y, win.w, win.h, 9 * u);
  ctx.fill();
  ctx.restore();

  const sideW = 112 * u;
  ctx.save();
  ctx.beginPath();
  ctx.roundRect(win.x, win.y, win.w, win.h, 9 * u);
  ctx.clip();
  ctx.fillStyle = c.side;
  ctx.fillRect(win.x, win.y, sideW, win.h);
  ctx.restore();
  titlebar(ctx, win.x, win.y, u);

  const rows = SIDEBAR.map((name, i) => {
    const rect = { x: win.x + 6 * u, y: win.y + 30 * u + i * 21 * u, w: sideW - 12 * u, h: 18 * u };
    if (i === activeRow) {
      ctx.fillStyle = c.active;
      ctx.beginPath();
      ctx.roundRect(rect.x, rect.y, rect.w, rect.h, 5 * u);
      ctx.fill();
    }
    ctx.fillStyle = i === activeRow ? c.text : c.muted;
    ctx.font = fontUI(9.5 * u, i === activeRow ? 500 : 400);
    ctx.textBaseline = 'middle';
    ctx.fillText(name, rect.x + 7 * u, rect.y + rect.h / 2 + 0.5);
    return { name, rect };
  });

  const mainX = win.x + sideW + 14 * u;
  const mainW = win.x + win.w - 14 * u - mainX;
  const mainClip = { x: win.x + sideW, y: win.y + 24 * u, w: win.w - sideW, h: win.h - 24 * u };
  ctx.save();
  ctx.beginPath();
  ctx.rect(mainClip.x, mainClip.y, mainClip.w, mainClip.h);
  ctx.clip();
  ctx.translate(0, -scrollY);
  ctx.fillStyle = c.text;
  ctx.font = fontUI(12.5 * u, 600);
  ctx.textBaseline = 'alphabetic';
  ctx.fillText(main === 'privacy' ? 'Privacy & Security' : 'General', mainX, win.y + 44 * u);

  const placed = list.map((card, i) => {
    const rect = { x: mainX, y: win.y + 56 * u + i * 46 * u, w: mainW, h: 38 * u };
    ctx.fillStyle = c.card;
    ctx.beginPath();
    ctx.roundRect(rect.x, rect.y, rect.w, rect.h, 7 * u);
    ctx.fill();
    ctx.fillStyle = c.text;
    ctx.font = fontUI(10 * u, 500);
    ctx.fillText(card.title, rect.x + 10 * u, rect.y + 16 * u);
    ctx.fillStyle = c.muted;
    ctx.font = fontUI(8.5 * u);
    ctx.fillText(card.sub, rect.x + 10 * u, rect.y + 28 * u);
    let control = null;
    if (card.control === 'toggle') {
      const on = toggles[i] || 0;
      control = { x: rect.x + rect.w - 38 * u, y: rect.y + 11 * u, w: 28 * u, h: 16 * u };
      ctx.fillStyle = on > 0.5 ? '#34c759' : c.off;
      ctx.beginPath();
      ctx.roundRect(control.x, control.y, control.w, control.h, 8 * u);
      ctx.fill();
      ctx.fillStyle = c.knob;
      ctx.beginPath();
      ctx.arc(control.x + 8 * u + 12 * u * on, control.y + 8 * u, 6.4 * u, 0, Math.PI * 2);
      ctx.fill();
    } else if (card.control === 'button') {
      control = { x: rect.x + rect.w - 56 * u, y: rect.y + 10 * u, w: 46 * u, h: 18 * u };
      ctx.fillStyle = c.button;
      ctx.beginPath();
      ctx.roundRect(control.x, control.y, control.w, control.h, 5 * u);
      ctx.fill();
      ctx.fillStyle = c.text;
      ctx.font = fontUI(8.5 * u, 500);
      ctx.textAlign = 'center';
      ctx.fillText(card.button || 'Open…', control.x + control.w / 2, control.y + 12.3 * u);
      ctx.textAlign = 'left';
    } else if (card.control === 'chevron') {
      control = { x: rect.x + rect.w - 18 * u, y: rect.y + 13 * u, w: 8 * u, h: 12 * u };
      ctx.strokeStyle = c.muted;
      ctx.lineWidth = 1.2;
      ctx.beginPath();
      ctx.moveTo(rect.x + rect.w - 16 * u, rect.y + 15 * u);
      ctx.lineTo(rect.x + rect.w - 12 * u, rect.y + 19 * u);
      ctx.lineTo(rect.x + rect.w - 16 * u, rect.y + 23 * u);
      ctx.stroke();
    }
    ctx.font = fontUI(10 * u, 500);
    const titleW = ctx.measureText(card.title).width;
    const shift = (r) => r && { ...r, y: r.y - scrollY };
    return {
      title: card.title,
      rect: shift(rect),
      control: shift(control),
      titleRect: { x: rect.x + 10 * u, y: rect.y + 8 * u - scrollY, w: titleW, h: 10 * u },
    };
  });
  ctx.restore();

  return { rows, row: (name) => rows.find((r) => r.name === name).rect, cards: placed, mainClip, win };
}

const DOC_LINES = [
  'Oko marks use a three-layer optical stack: a soft',
  'grounding halo, a directional gradient, and a fine',
  'inner core. It keeps every mark legible on a white',
  'PDF, a dark terminal, or two windows side by side.',
];

export function doc(ctx, env) {
  const { W, H, u } = env;
  ctx.fillStyle = env.dark ? '#0d0e11' : '#e6e5e1';
  ctx.fillRect(0, 0, W, H);
  const sheet = { x: 18 * u, y: 16 * u, w: W - 36 * u, h: H - 32 * u };
  ctx.fillStyle = env.dark ? '#16171a' : '#fbfaf7';
  ctx.beginPath();
  ctx.roundRect(sheet.x, sheet.y, sheet.w, sheet.h, 8 * u);
  ctx.fill();
  const left = sheet.x + 22 * u;
  ctx.fillStyle = env.dark ? 'rgba(244,243,238,0.42)' : '#8a8984';
  ctx.font = fontMono(7.5 * u, 500);
  ctx.fillText('DESIGN NOTE · MARKS', left, sheet.y + 26 * u);
  ctx.fillStyle = env.dark ? '#F4F3EE' : '#111216';
  ctx.font = fontUI(16 * u, 600);
  ctx.fillText('Quiet, alive, sharp', left, sheet.y + 50 * u);
  const textFont = fontUI(10.5 * u);
  ctx.font = textFont;
  ctx.fillStyle = env.dark ? 'rgba(244,243,238,0.78)' : '#2a2b2f';
  const baselines = DOC_LINES.map((line, i) => {
    const baseline = sheet.y + 80 * u + i * 19 * u;
    ctx.fillText(line, left, baseline);
    return baseline;
  });
  return {
    phrase(lineIndex, text) {
      ctx.font = textFont;
      const line = DOC_LINES[lineIndex];
      const at = line.indexOf(text);
      const x = left + ctx.measureText(line.slice(0, at)).width;
      const w = ctx.measureText(text).width;
      const baseline = baselines[lineIndex];
      return { x, y: baseline - 10 * u, w, h: 13 * u, baseline };
    },
  };
}

const CODE = [
  [['cm', '// Beat k opens and queues its marks']],
  [['kw', 'func '], ['fn', 'enqueueBeat'], ['tx', '(_ beat: Int, text: String) {']],
  [['tx', '    pendingMarks[beat] = stagedMarks']],
  [['tx', '    speech.'], ['fn', 'stream'], ['tx', '(text, beatId: beat)']],
  [['tx', '}']],
  [['tx', '']],
  [['cm', '// First PCM frame plays → release beat']],
  [['kw', 'func '], ['fn', 'onBeatAudioStart'], ['tx', '(_ beat: Int) {']],
  [['tx', '    pacer.'], ['fn', 'release'], ['tx', '(beat: beat)']],
  [['tx', '}']],
];

export function editor(ctx, env, { scrollY = 0 } = {}) {
  const { W, H, u } = env;
  const pal = env.dark
    ? { bg: '#111215', bar: '#17181c', cm: '#6b7080', kw: '#ff7ab2', fn: '#67b7ff', tx: '#d9d8d2', gutter: 'rgba(244,243,238,0.22)' }
    : { bg: '#ffffff', bar: '#f2f1ed', cm: '#8a8f99', kw: '#ad3da4', fn: '#2f6fd6', tx: '#1d1e22', gutter: 'rgba(0,0,0,0.25)' };
  ctx.fillStyle = pal.bg;
  ctx.fillRect(0, 0, W, H);
  ctx.fillStyle = pal.bar;
  ctx.fillRect(0, 0, W, 22 * u);
  titlebar(ctx, 0, 1 * u, u);
  ctx.fillStyle = pal.gutter;
  ctx.font = fontUI(8.5 * u, 500);
  ctx.textAlign = 'center';
  ctx.fillText('SpeechCoordinator.swift', W / 2, 14 * u);
  ctx.textAlign = 'left';

  const x0 = 34 * u;
  const lineH = 19 * u;
  const top = 44 * u - scrollY;
  const font = fontMono(9.5 * u);
  ctx.save();
  ctx.beginPath();
  ctx.rect(0, 22 * u, W, H - 22 * u);
  ctx.clip();
  ctx.font = font;
  const widths = CODE.map((tokens, i) => {
    const y = top + i * lineH;
    ctx.fillStyle = pal.gutter;
    ctx.textAlign = 'right';
    ctx.fillText(String(i + 1), x0 - 12 * u, y);
    ctx.textAlign = 'left';
    let x = x0;
    for (const [kind, text] of tokens) {
      ctx.fillStyle = pal[kind];
      ctx.fillText(text, x, y);
      x += ctx.measureText(text).width;
    }
    return x - x0;
  });
  ctx.restore();
  return {
    lines(i0, i1) {
      const w = Math.max(...widths.slice(i0, i1 + 1));
      return { x: x0, y: top + i0 * lineH - 10.5 * u, w, h: (i1 - i0) * lineH + 14 * u };
    },
    token(line, text) {
      ctx.font = font;
      const full = CODE[line].map(([, t]) => t).join('');
      const at = full.indexOf(text);
      return { x: x0 + ctx.measureText(full.slice(0, at)).width, y: top + line * lineH - 10 * u, w: ctx.measureText(text).width, h: 13.5 * u };
    },
  };
}

/**
 * A desktop with the notch and Oko's eyes. `gaze` is a unit-ish vector (−1..1);
 * the eyes sit on a ball, so the eye nearer the glance thins and the far one fattens.
 */
export function desktop(ctx, env, { gaze = [0, 0], tiles = true } = {}) {
  const { W, H, u } = env;
  const g = ctx.createLinearGradient(0, 0, W, H);
  if (env.dark) {
    g.addColorStop(0, '#15171c');
    g.addColorStop(1, '#0a0b0d');
  } else {
    g.addColorStop(0, '#dcdcd7');
    g.addColorStop(1, '#efeeea');
  }
  ctx.fillStyle = g;
  ctx.fillRect(0, 0, W, H);

  const placed = [];
  if (tiles) {
    const c = colors(env);
    const win = { x: 40 * u, y: 64 * u, w: W - 80 * u, h: H - 92 * u };
    ctx.fillStyle = c.window;
    ctx.beginPath();
    ctx.roundRect(win.x, win.y, win.w, win.h, 8 * u);
    ctx.fill();
    titlebar(ctx, win.x, win.y, u);
    const names = ['Budget.numbers', 'Notes.md', 'Trip.pdf', 'Photos', 'Invoice.pdf', 'Plan.key'];
    names.forEach((name, i) => {
      const col = i % 3;
      const row = Math.floor(i / 3);
      const rect = { x: win.x + 30 * u + col * ((win.w - 60 * u) / 3), y: win.y + 30 * u + row * 56 * u, w: 46 * u, h: 36 * u };
      ctx.fillStyle = env.dark ? '#2a2c33' : '#e4e3df';
      ctx.beginPath();
      ctx.roundRect(rect.x + 10 * u, rect.y, 26 * u, 24 * u, 4 * u);
      ctx.fill();
      ctx.fillStyle = c.muted;
      ctx.font = fontUI(7.5 * u);
      ctx.textAlign = 'center';
      ctx.fillText(name, rect.x + 23 * u, rect.y + 34 * u);
      ctx.textAlign = 'left';
      placed.push({ name, rect: { x: rect.x + 4 * u, y: rect.y - 3 * u, w: 38 * u, h: 42 * u } });
    });
  }

  // `gaze` may depend on where the tiles landed, so it can be a function of them.
  const notchRect = notch(ctx, env, { gaze: typeof gaze === 'function' ? gaze(placed) : gaze });
  return { notch: notchRect, tiles: placed };
}

/** The notch with Oko's eyes, drawn over any scene. Returns its rect. */
export function notch(ctx, env, { gaze = [0, 0] } = {}) {
  const { W, u } = env;
  const rect = { x: W / 2 - 62 * u, y: 0, w: 124 * u, h: 30 * u };
  ctx.fillStyle = '#000';
  ctx.beginPath();
  ctx.roundRect(rect.x, rect.y - 10 * u, rect.w, rect.h + 10 * u, 10 * u);
  ctx.fill();
  drawEyes(ctx, W / 2, rect.h / 2 + 0.5 * u, 15 * u, gaze);
  return rect;
}

/** A Spotlight-style search field centred on a desktop. Returns the field rect and where text starts. */
export function searchField(ctx, env, { text = '', caret = false } = {}) {
  const { W, H, u } = env;
  const field = { x: W * 0.2, y: H * 0.34, w: W * 0.6, h: 30 * u };
  ctx.save();
  ctx.shadowColor = 'rgba(0,0,0,0.35)';
  ctx.shadowBlur = 16 * u;
  ctx.fillStyle = env.dark ? 'rgba(38, 39, 44, 0.96)' : 'rgba(250, 250, 248, 0.97)';
  ctx.beginPath();
  ctx.roundRect(field.x, field.y, field.w, field.h, 10 * u);
  ctx.fill();
  ctx.restore();
  const ink = env.dark ? 'rgba(244,243,238,0.9)' : '#1b1c20';
  const faint = env.dark ? 'rgba(244,243,238,0.38)' : 'rgba(27,28,32,0.4)';
  ctx.strokeStyle = faint;
  ctx.lineWidth = 1.3 * u;
  ctx.beginPath();
  ctx.arc(field.x + 15 * u, field.y + field.h / 2 - 1 * u, 4.2 * u, 0, Math.PI * 2);
  ctx.moveTo(field.x + 18 * u, field.y + field.h / 2 + 2 * u);
  ctx.lineTo(field.x + 21 * u, field.y + field.h / 2 + 5 * u);
  ctx.stroke();
  const textX = field.x + 30 * u;
  ctx.font = fontUI(12 * u);
  ctx.textBaseline = 'middle';
  ctx.fillStyle = text ? ink : faint;
  ctx.fillText(text || 'Spotlight Search', textX, field.y + field.h / 2 + 0.5);
  if (caret) {
    const cx = textX + (text ? ctx.measureText(text).width + 1.5 * u : 0);
    ctx.fillStyle = ink;
    ctx.fillRect(cx, field.y + 8 * u, 1.2 * u, field.h - 16 * u);
  }
  return { field, textX };
}

function drawEyes(ctx, cx, cy, h, [gx, gy]) {
  const w = h * 0.43;
  const gap = h * 0.92;
  const reach = h * 0.5;
  for (const side of [-1, 1]) {
    const near = Math.sign(gx) === side ? Math.abs(gx) : 0;
    const far = Math.sign(gx) === -side ? Math.abs(gx) : 0;
    const ew = w * (1 - 0.32 * near + 0.14 * far);
    const eh = h * (1 - 0.1 * Math.max(0, gy) - 0.05 * near);
    const x = cx + side * gap / 2 + gx * reach;
    const y = cy + gy * reach * 0.55;
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(side * 0.052);
    ctx.fillStyle = '#F4F3EE';
    ctx.beginPath();
    ctx.roundRect(-ew / 2, -eh / 2, ew, eh, ew / 2);
    ctx.fill();
    ctx.restore();
  }
}
