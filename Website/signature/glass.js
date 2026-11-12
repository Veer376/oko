// Notch material study: switch the material and what is behind it, and tune
// the smoked glass. Nothing here is saved; "Copy values" gives the numbers.
import { Eyes } from '../eyes/engine.js';
import { icon } from '../island/icons.js';

const $ = (id) => document.getElementById(id);
const screen = $('screen'), knobs = $('knobs');
const NS = 'http://www.w3.org/2000/svg';

// The real eyes, small, in the band.
const eyes = new Eyes({ seed: 4 });
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
eyes.setReducedMotion(reduced.matches);
reduced.addEventListener('change', () => eyes.setReducedMotion(reduced.matches));
eyes.addView($('eyes'), { optical: 'micro' });
eyes.start();
$('send').innerHTML = icon('send');

// A page of code for the dark scene.
$('code').innerHTML = [
  '<b>struct</b> <u>Surface</u>: <u>View</u> {',
  '    <b>var</b> depth: <u>Double</u> = <s>0.55</s>',
  '    <b>var</b> body: <b>some</b> <u>View</u> {',
  '        <u>ZStack</u> {',
  '            <i>backdrop</i>.blur(radius: <s>25</s>)',
  '            <u>Color</u>.black.opacity(depth)',
  '            <i>rim</i>.stroke(.white.opacity(<s>0.14</s>))',
  '        }',
  '        .clipShape(<i>notch</i>)',
  '    }',
  '}',
  '',
  '<b>extension</b> <u>Surface</u> {',
  '    <b>func</b> <i>lit</i>(by light: <u>Angle</u>) -> <b>some</b> <u>View</u> {',
  '        overlay(<i>sheen</i>(light).blendMode(.plusLighter))',
  '    }',
  '}',
].join('\n');

function choose(group, key, value) {
  screen.dataset[key] = value;
  for (const button of $(group).querySelectorAll('button')) button.setAttribute('aria-pressed', String(button.dataset[key] === value));
  if (key === 'material') knobs.toggleAttribute('data-off', value !== 'glass');
}
for (const button of $('materials').querySelectorAll('button')) button.addEventListener('click', () => choose('materials', 'material', button.dataset.material));
for (const button of $('scenes').querySelectorAll('button')) button.addEventListener('click', () => choose('scenes', 'scene', button.dataset.scene));
$('drift').addEventListener('click', (event) => {
  const on = screen.toggleAttribute('data-drift');
  event.currentTarget.setAttribute('aria-pressed', String(on));
});

// [css variable, label, min, max, step, default, format]
const KNOBS = [
  ['blur', 'Blur', 0, 60, 1, 25, (v) => `${v} px`],
  ['depth', 'How dark at the bottom', 0.4, 1, 0.01, 0.55, (v) => `${Math.round(v * 100)}%`],
  ['rim', 'Rim and sheen', 0, 2, 0.05, 0, (v) => `${v.toFixed(2)}×`],
  ['grain', 'Grain', 0, 0.4, 0.01, 0, (v) => v.toFixed(2)],
  ['pan', 'Move what is behind', -100, 100, 1, 0, (v) => String(v)],
];
const sync = [];
for (const [name, label, min, max, step, initial, format] of KNOBS) {
  const row = document.createElement('label');
  const text = document.createElement('span'); text.textContent = label;
  const value = document.createElement('output');
  const input = Object.assign(document.createElement('input'), { type: 'range', min, max, step, value: initial });
  const apply = () => { screen.style.setProperty(`--${name}`, input.value); value.textContent = format(Number(input.value)); };
  input.addEventListener('input', apply);
  sync.push(() => { input.value = initial; apply(); });
  row.append(text, value, input);
  if (name === 'pan') row.style.gridColumn = '1 / 3';
  knobs.append(row);
  apply();
}
const tools = document.createElement('div');
tools.style.cssText = 'display:flex;gap:6px;grid-column:-2/-1;justify-self:end';
const reset = Object.assign(document.createElement('button'), { type: 'button', textContent: 'Reset' });
reset.addEventListener('click', () => sync.forEach((run) => run()));
const copy = Object.assign(document.createElement('button'), { type: 'button', textContent: 'Copy values' });
copy.addEventListener('click', async () => {
  const text = JSON.stringify(Object.fromEntries(KNOBS.slice(0, 4).map(([name]) => [name, Number(screen.style.getPropertyValue(`--${name}`))])));
  try { await navigator.clipboard.writeText(text); copy.textContent = 'Copied'; } catch { copy.textContent = text; }
  setTimeout(() => { copy.textContent = 'Copy values'; }, 1600);
});
tools.append(reset, copy);
knobs.append(tools);
