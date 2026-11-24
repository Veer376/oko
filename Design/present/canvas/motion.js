// Arrive and leave for elements inside a canvas part, played from script. The renderer re-attaches
// an html part on every render, and a browser restarts CSS animations on re-attach (an arrival
// would flicker each time a later statement lands); script animations carry on. The timing is
// the motion tokens in canvas.css, read from the element, so Reduce Motion and a canvas style
// apply as they do to CSS; the shape of each move is here. render.js and html.js call these; the
// motion study (studies/motion/) shows them.
//
//   arrive(el, order)  ─► rises --canvas-rise and fades in over --canvas-enter, --canvas-ease,
//                         order × --canvas-stagger late (at most 8 steps). Shapes inside an SVG
//                         only fade: a translate would fight their own transform.
//   leave(el)          ─► fades and sinks half a rise over --canvas-leave, --canvas-ease-leave;
//                         resolves when it's done, and the caller takes the element out.

/** A token's value on this element: a length or a duration in ms, or the raw text. */
function token(el, name, fallback) {
  const value = getComputedStyle(el).getPropertyValue(name).trim();
  return value || fallback;
}

function ms(el, name, fallback) {
  const value = token(el, name, '');
  if (value.endsWith('ms')) return parseFloat(value);
  if (value.endsWith('s')) return parseFloat(value) * 1000;
  return fallback;
}

const insideSvg = (el) => el instanceof SVGElement && !(el instanceof SVGSVGElement);

/** Plays an element's arrival; returns the Animation. */
export function arrive(el, order = 0) {
  const rise = token(el, '--canvas-rise', '6px');
  const from = insideSvg(el) ? { opacity: 0 } : { opacity: 0, translate: `0 ${rise}` };
  return el.animate([from, {}], {
    duration: ms(el, '--canvas-enter', 320),
    delay: Math.min(order, 8) * ms(el, '--canvas-stagger', 60),
    easing: token(el, '--canvas-ease', 'cubic-bezier(0.2, 0.7, 0.2, 1)'),
    fill: 'backwards',
  });
}

/** Plays an element's exit; resolves when it has finished (or was cancelled). */
export function leave(el) {
  el.style.pointerEvents = 'none';
  const sink = `calc(${token(el, '--canvas-rise', '6px')} * 0.5)`;
  const to = insideSvg(el) ? { opacity: 0 } : { opacity: 0, translate: `0 ${sink}` };
  const animation = el.animate([{}, to], {
    duration: ms(el, '--canvas-leave', 200),
    easing: token(el, '--canvas-ease-leave', 'cubic-bezier(0.4, 0, 1, 1)'),
    fill: 'forwards',
  });
  return animation.finished.catch(() => {});
}
