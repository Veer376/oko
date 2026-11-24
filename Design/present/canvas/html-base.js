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

/** Oko's look inside an HTML part: tokens, type, defaults, a few classes, and transitions. */
export const HTML_PART_BASE = `
:host{display:block;color:var(--oko-text);font:14px/1.45 var(--oko-font);
--text:var(--oko-text);--secondary:var(--oko-secondary);--faint:var(--oko-faint);--line:var(--oko-line);
--fill:color-mix(in srgb,var(--oko-text) 8%,var(--oko-surface));--fill-2:color-mix(in srgb,var(--oko-text) 16%,var(--oko-surface));
--fill-3:color-mix(in srgb,var(--oko-text) 30%,var(--oko-surface));--tint:var(--fill-2);
--edge:color-mix(in srgb,var(--oko-text) 22%,transparent);--surface:var(--canvas-card-fill,var(--oko-tint));
--blue:var(--oko-blue);--pink:var(--oko-pink);--violet:var(--oko-violet);--teal:var(--oko-teal);--focus:var(--blue);
--accent:var(--oko-text);--success:var(--oko-success);--warning:var(--oko-warning);--danger:var(--oko-error);
--error:var(--oko-error);--mono:var(--oko-font-mono)}
*,*::before,*::after{box-sizing:border-box;transition:left .5s ease,top .5s ease,right .5s ease,bottom .5s ease,
transform .5s ease,width .5s ease,height .5s ease,background-color .35s,color .35s,border-color .35s,opacity .35s,
fill .35s,stroke .35s,cx .5s ease,cy .5s ease,x .5s ease,y .5s ease,r .5s ease}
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
svg :is(line,polyline):not([stroke],[stroke] *){stroke:var(--secondary)}
:where(.card){padding:9px 12px;border-radius:var(--canvas-card-radius,12px);background:var(--surface);border:1px solid var(--canvas-card-rim,var(--line))}
:where(.pill){display:inline-block;padding:2px 9px;border-radius:999px;font-size:12px;background:var(--surface);border:1px solid var(--line)}
:where(.box){display:inline-grid;place-items:center;min-width:2.6em;min-height:2.6em;padding:4px 10px;border-radius:calc(var(--canvas-card-radius,14px) * .7);
border:1.5px solid var(--edge);background:var(--surface);font-weight:600;line-height:1.2;font-variant-numeric:tabular-nums;text-align:center}
:where(.big){font-size:26px;font-weight:600;line-height:1.1;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
:where(.row){display:flex;gap:8px;align-items:center;flex-wrap:wrap} :where(.col){display:flex;flex-direction:column;gap:8px}
:where(.cols){display:grid;grid-auto-flow:column;grid-auto-columns:minmax(0,1fr);gap:8px}
:where(.row,.col,.cols):not(:last-child){margin-bottom:10px}
:where(.accent){--tone:var(--accent)} :where(.focus){--tone:var(--focus)} :where(.success){--tone:var(--success)}
:where(.warning){--tone:var(--warning)} :where(.danger){--tone:var(--danger)} :where(.blue){--tone:var(--blue)}
:where(.pink){--tone:var(--pink)} :where(.violet){--tone:var(--violet)} :where(.teal){--tone:var(--teal)}
:where(.accent,.focus,.success,.warning,.danger,.blue,.pink,.violet,.teal){color:color-mix(in oklab,var(--tone) 72%,var(--text))}
:where(.accent,.focus):not(.card,.pill,.box){font-weight:600}
:where(svg) :where(.accent,.focus,.success,.warning,.danger,.blue,.pink,.violet,.teal){color:var(--tone)}
:where(.card,.pill,.box):where(.accent,.focus,.success,.warning,.danger,.blue,.pink,.violet,.teal){color:inherit;
border-color:var(--tone);background:color-mix(in srgb,var(--tone) 13%,var(--surface))}
`;
