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
// Things that can be pressed are the only raised, squared things on a canvas, so they never read as
// a label (a pill is flat and fully round):
//   <button ask>      solid, in the canvas's colour: pressing it speaks to Oko
//   <button reveal>   the card surface with a chevron that turns over when its element is open
// An <img> gets a rim and round corners; class "plain" takes them off, "invert-dark" flips line art
// in the dark theme.
//
// Component tags (components.js builds their insides) take their look here: <card>, <stat>, <steps>
// with <step>, <note>, <icon>, the two buttons and a link. A meaning or hue class on one colours its
// accents, never its words:
//   <card class="focus">   rim, wash and halo in the canvas's colour; its icon tile and tag follow
//   <step class="focus">   the number's disc is filled
//   <stat class="danger">  only the change is coloured (without a class the change's own sign decides)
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
//   What the sentence being spoken brought (data-oko-lit) is outlined in --lit-line, the canvas's
//   colour, with nothing filled behind it, so the model's own colours show through. The outline
//   breathes while the sentence plays, lingers 0.3 s once it ends, then fades over 0.4 s
//   (data-oko-unlit). It comes and goes with the voice, unlike .focus, which is the model's pick.
//
//     words, a card, a box     the outline's gap grows and shrinks (--lit-gap, + 2 px)
//     a table row              lines along its cells' edges fade to --lit-rest and back
//     a shape in a drawing     a glow around it fades to --lit-rest and back
//
//   Each breath animates a property that has no transition on a lit element; with both, WebKit
//   runs them against each other. Under Reduce Motion the outline is still.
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
--lit:0 0 0 3px color-mix(in srgb,var(--focus) 18%,transparent);--dim:.35;--lit-line:var(--focus);--lit-rest:color-mix(in srgb,var(--focus) 40%,transparent);--lit-gap:3px;--lit-breath:1.3s;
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
:where([data-oko-lit],[data-oko-unlit]){outline:2px solid transparent;outline-offset:var(--lit-gap);border-radius:6px}
:where(card,stat,note,step,.card,.box,.pill):is([data-oko-lit],[data-oko-unlit]){--lit-gap:1px}
[data-oko-lit]{outline-color:var(--lit-line);animation:oko-breathe var(--lit-breath) ease-in-out infinite alternate}
[data-oko-unlit]{transition:${transition(['outline-color'])},outline-color .4s ease .3s,outline-offset .4s ease}
:where(tr,thead,tbody):is([data-oko-lit],[data-oko-unlit]){outline:none;animation:none}
:where(tr[data-oko-lit],[data-oko-lit]>tr)>*{box-shadow:inset 0 2px 0 var(--lit-line),inset 0 -2px 0 var(--lit-line);animation:oko-breathe-row var(--lit-breath) ease-in-out infinite alternate;transition:${transition(['box-shadow'])}}
:where(tr[data-oko-lit],[data-oko-lit]>tr)>:first-child{box-shadow:inset 0 2px 0 var(--lit-line),inset 0 -2px 0 var(--lit-line),inset 2px 0 0 var(--lit-line);animation-name:oko-breathe-row-first}
:where(tr[data-oko-lit],[data-oko-lit]>tr)>:last-child{box-shadow:inset 0 2px 0 var(--lit-line),inset 0 -2px 0 var(--lit-line),inset -2px 0 0 var(--lit-line);animation-name:oko-breathe-row-last}
:where(tr[data-oko-unlit],[data-oko-unlit]>tr)>*{transition:${transition(['box-shadow'])},box-shadow .4s ease .3s}
svg [data-oko-lit]{outline:none;filter:drop-shadow(0 0 3px var(--lit-line));animation:oko-breathe-glow var(--lit-breath) ease-in-out infinite alternate}
svg [data-oko-unlit]{outline:none;transition:${TRANSITION},filter .4s ease .3s}
@keyframes oko-breathe{to{outline-offset:calc(var(--lit-gap) + 2px)}}
@keyframes oko-breathe-row{to{box-shadow:inset 0 2px 0 var(--lit-rest),inset 0 -2px 0 var(--lit-rest)}}
@keyframes oko-breathe-row-first{to{box-shadow:inset 0 2px 0 var(--lit-rest),inset 0 -2px 0 var(--lit-rest),inset 2px 0 0 var(--lit-rest)}}
@keyframes oko-breathe-row-last{to{box-shadow:inset 0 2px 0 var(--lit-rest),inset 0 -2px 0 var(--lit-rest),inset -2px 0 0 var(--lit-rest)}}
@keyframes oko-breathe-glow{to{filter:drop-shadow(0 0 3px var(--lit-rest))}}
@media (prefers-reduced-motion:reduce){[data-oko-lit],:where(tr[data-oko-lit],[data-oko-lit]>tr)>*{animation:none!important}}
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
:where(.card,.pill,.box,card):where(${ALL_TONE_SEL}){color:inherit;
border-color:var(--tone);background:color-mix(in srgb,var(--tone) 13%,var(--surface))}
:where(.card,.pill,.box,card):where(.focus){box-shadow:var(--lit)}
[hidden]{display:none!important}
:where(icon){display:inline-block;flex:none;width:1.15em;height:1.15em;vertical-align:-.2em}
:where(icon) svg{display:block;width:100%;height:100%}
:where(card){display:flex;gap:10px;align-items:flex-start;padding:10px 12px;border-radius:var(--canvas-card-radius,12px);background:var(--surface);border:1px solid var(--canvas-card-rim,var(--line))}
:where(card):not(:last-child){margin-bottom:8px} :where(.cols)>:where(card){margin-bottom:0;flex-direction:column}
:where(card)>icon{width:32px;height:32px;padding:7px;border-radius:9px;color:color-mix(in oklab,var(--tone,var(--focus)) 80%,var(--text));background:color-mix(in srgb,var(--tone,var(--focus)) 15%,var(--surface))}
.c-main{flex:1;min-width:0} .c-head{display:flex;gap:8px;align-items:baseline;flex-wrap:wrap} .c-title{font-weight:600}
.c-tag{padding:1px 8px;border-radius:999px;font-size:11.5px;color:var(--secondary);background:color-mix(in srgb,var(--text) 7%,transparent)}
:where(card):where(${ALL_TONE_SEL}) .c-tag{color:color-mix(in oklab,var(--tone) 70%,var(--text));background:color-mix(in srgb,var(--tone) 16%,transparent)}
.c-body{font-size:13px;color:var(--secondary)} .c-head+.c-body{margin-top:1px}
:where(stat){display:inline-flex;flex-direction:column;gap:1px;vertical-align:top;margin:0 24px 10px 0}
:where(.cols,.row)>:where(stat){margin:0} :where(stat):where(${ALL_TONE_SEL}){color:inherit;font-weight:inherit}
.s-label{display:flex;gap:5px;align-items:center;font-size:12px;color:var(--secondary)}
.s-value{font-size:30px;font-weight:600;line-height:1.12;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
.s-change{font-size:13.5px;font-weight:600;font-variant-numeric:tabular-nums;color:var(--secondary)}
.s-change:where(.up){color:color-mix(in oklab,var(--success) 86%,var(--text))} .s-change:where(.down){color:color-mix(in oklab,var(--danger) 86%,var(--text))}
:where(stat):where(.success,.warning,.danger) .s-change{color:color-mix(in oklab,var(--tone) 86%,var(--text))}
:where(steps){display:block;counter-reset:oko-step} :where(steps):not(:last-child){margin-bottom:10px}
:where(step){display:flex;gap:10px;position:relative;padding-bottom:12px;counter-increment:oko-step} :where(step):last-child{padding-bottom:0}
:where(step):not(:last-child)::before{content:"";position:absolute;left:10.5px;top:25px;bottom:3px;width:1px;background:var(--line)}
.st-mark{flex:none;display:grid;place-items:center;width:22px;height:22px;border-radius:50%;font-size:11.5px;font-weight:600;font-variant-numeric:tabular-nums;background:var(--fill-2)}
.st-mark::before{content:counter(oko-step)}
:where(step):where(${ALL_TONE_SEL}){color:inherit;font-weight:inherit} :where(step):where(${ALL_TONE_SEL}) .st-mark{background:var(--tone);color:var(--oko-surface)}
.st-main{flex:1;min-width:0} .st-head{display:flex;gap:8px;align-items:baseline;flex-wrap:wrap}
.st-when{font-size:12px;color:var(--secondary);font-variant-numeric:tabular-nums} .st-body{font-size:13px;color:var(--secondary)}
:where(note){display:flex;gap:9px;align-items:flex-start;padding:9px 12px;border-radius:10px;font-size:13px;
background:color-mix(in srgb,var(--tone,var(--text)) 9%,var(--surface));border:1px solid color-mix(in srgb,var(--tone,var(--text)) 26%,transparent)}
:where(note):where(${ALL_TONE_SEL}){color:inherit;font-weight:inherit} :where(note):not(:last-child){margin-bottom:8px}
:where(note)>icon{width:16px;height:16px;margin-top:1.5px;color:color-mix(in oklab,var(--tone,var(--secondary)) 82%,var(--text))} .n-body{flex:1;min-width:0}
:where(button){display:inline-flex;align-items:center;gap:6px;padding:6px 14px;border-radius:9px;font:inherit;font-size:13px;font-weight:600;cursor:pointer;
color:#fff;background:color-mix(in oklab,var(--focus) 80%,#000);border:1px solid color-mix(in oklab,var(--focus) 68%,#000);box-shadow:0 1px 2px rgb(0 0 0/.16),inset 0 1px 0 rgb(255 255 255/.2)}
:where(button):hover{background:color-mix(in oklab,var(--focus) 72%,#000)} :where(button):active{scale:.97} :where(button):disabled{opacity:.55;cursor:default}
:where(button):focus-visible,:where(a[data-href]):focus-visible{outline:2px solid var(--focus);outline-offset:2px}
:where(button)+:where(button){margin-left:4px}
:where(button[reveal]){color:var(--text);background:var(--surface);border-color:var(--edge);box-shadow:0 1px 2px rgb(0 0 0/.1)} :where(button[reveal]):hover{background:var(--fill)}
:where(button[reveal])::after{content:"";width:6px;height:6px;margin-left:2px;border-right:1.7px solid var(--secondary);border-bottom:1.7px solid var(--secondary);rotate:45deg;translate:0 -2px}
:where(button[reveal][aria-expanded=true])::after{rotate:225deg;translate:0 2px}
:where(img){display:block;max-width:100%;max-height:360px;height:auto;margin:0 0 8px;border-radius:10px;border:1px solid var(--line)}
:where(img.plain){border:0;border-radius:0} :where(img.invert-dark){filter:var(--canvas-invert,none)} :where(.row,.cols)>:where(img){flex:none;margin-bottom:0}
:where(a[data-href]){cursor:pointer;color:color-mix(in oklab,var(--focus) 76%,var(--text));text-decoration:underline;text-underline-offset:2px;
text-decoration-color:color-mix(in srgb,var(--focus) 42%,transparent)}
:where(a[data-href])::after{content:"↗";margin-left:2px;font-size:.8em}
:where(button)+:where(table,div,p,ul,ol,steps,card,note){margin-top:8px}
:where(th,td).col-pick{padding-left:8px;background:color-mix(in srgb,var(--focus) 11%,transparent)}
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
