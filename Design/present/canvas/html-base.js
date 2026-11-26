// The look of an html() part: Oko's tokens, type, defaults, the classes the model may use, and the
// transitions every later add() animates with. html.js puts it at the top of each part's shadow root.
// It is the canvas signature's file for html parts; html.js owns how parts are built and grown.
//
// Colour follows one rule: ink at rest, light for what the voice is on now.
//   ink       --text --secondary --faint --line            words, lines, edges
//   fills     --fill --fill-2 --fill-3                      soft to strong greys for areas
//   focus     --focus                                       Oko's light: what's being talked about now
//   kinds     --blue --pink --violet --teal                 telling things apart, used in this order
//   meaning   --success --warning --danger                  always with words beside them
// Fills are solid: ink mixed into the canvas style's surface. Models treat a colour name as solid
// and fade it themselves (stop-opacity, opacity), so a pre-faded wash would vanish. --tint is an
// older name for --fill-2. Cards and pills sit on the canvas card surface, so an html .card looks
// like a card() in every canvas style.
//
// Pictures: the defaults sit on the <svg> and are inherited, so a fill, stroke or font-size the
// model writes on a shape or a group always wins; only a line with no stroke anywhere above it
// gets one. Classes are wrapped in :where() so any rule the model writes beats them.
//
// Motion uses the canvas tokens in canvas.css (with fallbacks for a part shown elsewhere):
//   a later add() changes a rule ─► position and size slide on --canvas-spring over --canvas-move
//                                 ─► colour, opacity, fill, stroke fade over --canvas-tone
//                                 ─► stroke-dashoffset runs over --canvas-draw (a line drawing itself)
//   new and leaving elements      ─► arrive() and leave() in motion.js, played by the engine
//   --lit is the focus halo, --dim the opacity for what the voice has moved past.
// Reduce Motion: positions jump, colours still fade, and loops the model wrote play once.
//
// Loops (anim-pulse, anim-float, anim-spin, anim-wave) and a later rule on the same element:
//   #glow{opacity:0}  on an anim-pulse element  ─► hidden at once, with no fade; its scale still pulses
//   #bar{transform:…} on an anim-wave element   ─► sits where the rule says; the wave stops
// A looping element takes no transition on the properties its loop animates. With one, WebKit keeps
// the transition and the loop running against each other and the rule never shows.

const MOVES = ['left', 'top', 'right', 'bottom', 'width', 'height', 'transform', 'translate', 'rotate', 'scale', 'cx', 'cy', 'r', 'rx', 'ry', 'x', 'y'];
const TONES = ['color', 'background-color', 'border-color', 'outline-color', 'box-shadow', 'opacity', 'fill', 'stroke', 'fill-opacity', 'stroke-opacity', 'stroke-width'];
const TIMED = [
  ...MOVES.map((p) => [p, 'var(--oko-move) var(--oko-spring)']),
  ...TONES.map((p) => [p, 'var(--oko-tone) var(--oko-ease)']),
  ['stroke-dashoffset', 'var(--oko-draw) var(--oko-ease)'],
];
/** The transition list, without the properties in `except`. */
const transition = (except = []) => TIMED.filter(([p]) => !except.includes(p)).map((t) => t.join(' ')).join(',');
const TRANSITION = transition();
/** The tones that still fade under Reduce Motion. */
const CALM_TONES = ['color', 'background-color', 'border-color', 'outline-color', 'box-shadow', 'opacity', 'fill', 'stroke'];
/** What each loop's keyframes animate. */
const PULSES = ['opacity', 'transform'];
const TURNS = ['transform'];

export const HUES = ['blue', 'orange', 'violet', 'green', 'pink', 'amber', 'teal', 'red'];
const HUE_VARS = HUES.flatMap((h) => [
  `--${h}:var(--oko-${h})`,
  ...[1, 2, 3, 4, 5].map((n) => `--${h}-${n}:var(--oko-${h}-${n})`),
]).join(';');
const HUE_TONES = HUES.map((h) => `:where(.${h}){--tone:var(--${h})}`).join(' ');
const ALL_TONE_SEL = ['.accent', '.focus', '.success', '.warning', '.danger', ...HUES.map((h) => `.${h}`)].join(',');

/** Oko's look inside an HTML part: tokens, type, defaults, a few classes, and motion. */
export const HTML_PART_BASE = `
:host{display:block;color:var(--oko-text);font:14px/1.45 var(--oko-font);
--text:var(--oko-text);--secondary:var(--oko-secondary);--faint:var(--oko-faint);--line:var(--oko-line);
--fill:color-mix(in srgb,var(--oko-text) 8%,var(--oko-surface));--fill-2:color-mix(in srgb,var(--oko-text) 16%,var(--oko-surface));
--fill-3:color-mix(in srgb,var(--oko-text) 30%,var(--oko-surface));--tint:var(--fill-2);
--edge:color-mix(in srgb,var(--oko-text) 22%,transparent);--surface:var(--canvas-card-fill,var(--oko-tint));
${HUE_VARS};--focus:var(--canvas-focus,var(--blue));
--focus-soft:color-mix(in srgb,var(--focus) 16%,transparent);
--accent:var(--oko-text);--success:var(--oko-success);--warning:var(--oko-warning);--danger:var(--oko-error);
--error:var(--oko-error);--mono:var(--oko-font-mono);
--lit:0 0 0 3px color-mix(in srgb,var(--focus) 18%,transparent);--dim:.35;
--oko-move:var(--canvas-move,520ms);--oko-tone:var(--canvas-tone,240ms);--oko-draw:var(--canvas-draw,460ms);
--oko-ease:var(--canvas-ease,cubic-bezier(.2,.7,.2,1));--oko-spring:var(--canvas-spring,cubic-bezier(.2,.7,.2,1))}
*,*::before,*::after{box-sizing:border-box;transition:${TRANSITION}}
@media (prefers-reduced-motion:reduce){*,*::before,*::after{animation-iteration-count:1!important;
transition-property:${CALM_TONES.join(',')}!important;
transition-duration:var(--oko-tone)!important;transition-timing-function:var(--oko-ease)!important}
.anim-pulse{transition-property:${CALM_TONES.filter((p) => !PULSES.includes(p)).join(',')}!important}}
p,ul,ol,table,pre,h1,h2,h3,h4{margin:0 0 6px} :is(p,ul,ol,table,pre):last-child{margin-bottom:0}
h1,h2,h3,h4{font-weight:600;line-height:1.3} h1{font-size:17px;letter-spacing:-.01em} h2{font-size:15.5px} h3{font-size:14.5px}
h4{font-size:12px;color:var(--secondary)} ul,ol{padding-left:20px} li{margin:2px 0} li::marker{color:var(--faint)}
b,strong,th{font-weight:600} small,.small{font-size:12px} .muted{color:var(--secondary)}
code,.mono{font:12.5px/1.4 var(--mono)} code{padding:1px 4px;border-radius:4px;background:color-mix(in srgb,var(--text) 7%,transparent)}
pre{padding:8px 10px;border-radius:8px;overflow-x:auto;background:color-mix(in srgb,var(--text) 5%,transparent)} pre code{padding:0;background:none}
table{width:100%;border-collapse:collapse;font-size:13px;font-variant-numeric:tabular-nums} th{text-align:left;font-size:12px;color:var(--secondary)}
th,td{padding:5px 8px 5px 0;border-bottom:1px solid var(--line);vertical-align:top}
svg{overflow:visible;max-width:100%} svg:not([fill]){fill:currentColor} svg:not([font-size]){font-size:12px}
svg:not([font-family]){font-family:var(--oko-font)} svg:not([stroke-linecap]){stroke-linecap:round} svg:not([stroke-linejoin]){stroke-linejoin:round}
svg [stroke-dasharray]:not([stroke-linecap]){stroke-linecap:butt}
svg :is(line,polyline):not([stroke],[stroke] *){stroke:var(--secondary)}
svg polyline:not([fill]),svg path[stroke]:not([fill]){fill:none}
:where(.hl){background:var(--focus-soft);border-radius:4px}
:where(.card){padding:9px 12px;border-radius:var(--canvas-card-radius,12px);background:var(--surface);border:1px solid var(--canvas-card-rim,var(--line))}
:where(.pill){display:inline-block;padding:2px 9px;border-radius:999px;font-size:12px;background:var(--surface);border:1px solid var(--line)}
:where(.box){display:inline-block;align-content:center;vertical-align:middle;min-width:2.6em;min-height:2.6em;padding:4px 10px;border-radius:calc(var(--canvas-card-radius,14px) * .7);
border:1.5px solid var(--edge);background:var(--surface);font-weight:600;line-height:1.2;font-variant-numeric:tabular-nums;text-align:center}
:where(.big){font-size:26px;font-weight:600;line-height:1.1;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
:where(.row){display:flex;gap:8px;align-items:center;flex-wrap:wrap} :where(.col){display:flex;flex-direction:column;gap:8px}
:where(.cols){display:grid;grid-auto-flow:column;grid-auto-columns:minmax(0,1fr);gap:8px}
:where(.row,.col,.cols):not(:last-child){margin-bottom:10px}
:where(.accent){--tone:var(--accent)} :where(.focus){--tone:var(--focus)} :where(.success){--tone:var(--success)}
:where(.warning){--tone:var(--warning)} :where(.danger){--tone:var(--danger)} ${HUE_TONES}
:where(${ALL_TONE_SEL}){color:color-mix(in oklab,var(--tone) 72%,var(--text))}
:where(.accent,.focus):not(.card,.pill,.box){font-weight:600}
:where(svg) :where(${ALL_TONE_SEL}){color:var(--tone)}
:where(.card,.pill,.box):where(${ALL_TONE_SEL}){color:inherit;
border-color:var(--tone);background:color-mix(in srgb,var(--tone) 13%,var(--surface))}
:where(.card,.pill,.box):where(.focus){box-shadow:var(--lit)}
:where(.glow){border:1.5px solid transparent;background:linear-gradient(135deg,color-mix(in srgb,var(--oko-signature-downloadWarm) 10%,var(--surface)),color-mix(in srgb,var(--oko-signature-downloadRose) 10%,var(--surface)),color-mix(in srgb,var(--oko-signature-downloadViolet) 10%,var(--surface)),color-mix(in srgb,var(--oko-signature-downloadCool) 10%,var(--surface))) padding-box,linear-gradient(135deg,var(--oko-signature-downloadWarm),var(--oko-signature-downloadRose),var(--oko-signature-downloadViolet),var(--oko-signature-downloadCool)) border-box}
@keyframes oko-pulse{0%,100%{opacity:1;transform:scale(1)}50%{opacity:.45;transform:scale(.92)}}
@keyframes oko-float{0%,100%{transform:translateY(0)}50%{transform:translateY(-4px)}}
@keyframes oko-spin{to{transform:rotate(360deg)}}
@keyframes oko-wave{0%,100%{transform:scaleY(.35)}50%{transform:scaleY(1)}}
:where(.anim-pulse){animation:oko-pulse 2s ease-in-out infinite;transform-box:fill-box;transform-origin:center;transition:${transition(PULSES)}}
:where(.anim-float){animation:oko-float 3s ease-in-out infinite;transform-box:fill-box;transform-origin:center}
:where(.anim-spin){animation:oko-spin 12s linear infinite;transform-box:fill-box;transform-origin:center}
:where(.anim-wave){animation:oko-wave 1.4s ease-in-out infinite;transform-box:fill-box;transform-origin:bottom}
:where(.anim-float,.anim-spin,.anim-wave){transition:${transition(TURNS)}}
`;
