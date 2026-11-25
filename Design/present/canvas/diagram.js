// Diagram text: Mermaid source drawn as SVG in Oko's look. Mermaid renders asynchronously and the
// stage renders synchronously, so each (theme, text) is rendered once into a cache:
//
//   diagramSvg(text, theme, onReady)
//     cached   → { svg } or { error }
//     missing  → null, starts the render, calls onReady() when the cache has it
//
// Mermaid is pinned and loaded from jsDelivr on first use. The model's own styling
// (style, classDef, %%{init}) is dropped so every diagram looks like Oko.

export const FONT = '13px/1.3 Geist, -apple-system, system-ui, sans-serif';
const MERMAID = 'https://cdn.jsdelivr.net/npm/mermaid@11.4.1/dist/mermaid.esm.min.mjs';

// Oko's tokens per theme (Design/oko.css), as Mermaid theme variables.
const THEMES = {
  light: { text: '#0B0B0C', secondary: '#5E5D59', line: '#DDDCD6', tint: '#F2F1EC', surface: '#FFFFFF', accent: '#FF532D' },
  dark: { text: '#F4F3EE', secondary: '#ABAAA7', line: '#3A3A38', tint: '#141413', surface: '#0D0D0E', accent: '#FF532D' },
};

let loading = null;
const cache = new Map();
const pending = new Map();
let counter = 0;
let queue = Promise.resolve();

function load() {
  loading ??= import(/* @vite-ignore */ MERMAID).then((m) => m.default);
  return loading;
}

function variables(theme) {
  const t = THEMES[theme] || THEMES.light;
  return {
    fontFamily: 'Geist, -apple-system, system-ui, sans-serif',
    fontSize: '13px',
    background: t.surface,
    primaryColor: t.tint,
    primaryTextColor: t.text,
    primaryBorderColor: t.line,
    secondaryColor: t.tint,
    tertiaryColor: t.surface,
    lineColor: t.secondary,
    textColor: t.text,
    mainBkg: t.tint,
    nodeBorder: t.line,
    clusterBkg: t.surface,
    clusterBorder: t.line,
    edgeLabelBackground: t.surface,
    actorBkg: t.tint,
    actorBorder: t.line,
    actorTextColor: t.text,
    actorLineColor: t.line,
    signalColor: t.secondary,
    signalTextColor: t.text,
    noteBkgColor: t.surface,
    noteBorderColor: t.line,
    noteTextColor: t.text,
    sectionBkgColor: t.tint,
    altSectionBkgColor: t.surface,
    taskBkgColor: t.tint,
    taskBorderColor: t.line,
    taskTextColor: t.text,
    taskTextDarkColor: t.text,
    critBkgColor: t.accent,
    critBorderColor: t.accent,
    activeTaskBkgColor: t.tint,
    activeTaskBorderColor: t.accent,
    gridColor: t.line,
    todayLineColor: 'transparent',
    // Mind maps and journeys colour each branch from cScale; Oko keeps them one quiet tint.
    ...Object.fromEntries(Array.from({ length: 12 }, (_, i) => [[`cScale${i}`, t.tint], [`cScaleLabel${i}`, t.text], [`cScaleInv${i}`, t.line]]).flat()),
  };
}

const ALLOWED_CLASSES = new Set(['blue', 'orange', 'violet', 'green', 'pink', 'amber', 'teal', 'red', 'focus']);

/**
 * Drops styling the model wrote while keeping Oko's 8 hue classes and `focus`.
 * Only the latest `focus` class assignment is kept so earlier lit nodes return to rest.
 */
export function cleanSource(text) {
  const lines = text.split('\n');
  let lastFocusLine = -1;
  const kept = [];
  for (const raw of lines) {
    if (/^\s*(style|classDef|linkStyle)\s/.test(raw) || /^\s*%%\{.*\}%%\s*$/.test(raw)) continue;
    const classMatch = raw.match(/^\s*class\s+([^\s]+)\s+([\w-]+)\s*;?\s*$/);
    if (classMatch) {
      const cls = classMatch[2];
      if (!ALLOWED_CLASSES.has(cls)) continue;
      if (cls === 'focus') lastFocusLine = kept.length;
      kept.push(raw);
      continue;
    }
    const cleaned = raw.replace(/:::([\w-]+)/g, (m, cls) => (ALLOWED_CLASSES.has(cls) ? m : ''));
    if (/:::focus\b/.test(cleaned)) lastFocusLine = kept.length;
    kept.push(cleaned);
  }
  if (lastFocusLine >= 0) {
    for (let i = 0; i < lastFocusLine; i++) {
      if (/^\s*class\s+[^\s]+\s+focus\s*;?\s*$/.test(kept[i])) {
        kept[i] = null;
      } else {
        kept[i] = kept[i].replace(/:::focus\b/g, '');
      }
    }
  }
  return kept.filter((l) => l !== null).join('\n').trim();
}

let box = null;
function measuringBox() {
  if (!box) {
    box = document.createElement('div');
    box.className = 'oko-diagram-measure';
    box.style.cssText = `position:absolute;left:-10000px;top:0;width:1400px;visibility:hidden;font:${FONT}`;
    document.body.append(box);
  }
  return box;
}

export function diagramSvg(text, theme, onReady) {
  const key = `${theme}\n${text}`;
  if (cache.has(key)) return cache.get(key);
  if (!pending.has(key)) {
    // One render at a time: Mermaid's initialize() is global, so themes must not interleave.
    const job = queue.then(async () => {
      try {
        const mermaid = await load();
        mermaid.initialize({ startOnLoad: false, theme: 'base', themeVariables: variables(theme), securityLevel: 'strict', suppressErrorRendering: true, flowchart: { htmlLabels: true, curve: 'basis' }, gantt: { useWidth: 560, barHeight: 18, barGap: 6, topPadding: 36, leftPadding: 90, fontSize: 12, sectionFontSize: 12 } });
        // Measure labels in the same font the canvas draws them in (.oko-diagram), or they clip.
        const { svg } = await mermaid.render(`oko-diagram-${++counter}`, cleanSource(text), measuringBox());
        cache.set(key, { svg });
      } catch (e) {
        cache.set(key, { error: String(e?.message || e).split('\n')[0].slice(0, 160) });
      } finally {
        document.getElementById(`doko-diagram-${counter}`)?.remove();
        box?.replaceChildren();
        pending.delete(key);
      }
    });
    queue = job;
    pending.set(key, job);
  }
  pending.get(key).then(() => onReady?.());
  return null;
}
