// Oko's pen on the page: the loop the app draws around a control while it waits
// for you. It is the app's hand: the loop runs past where it began, opens a
// little as it goes, and leans the way the eyes do.
//
//   circle(target) ─────────────► a loop drawn over `target`, inside its window
//        the pointer comes near ──► --near 0…1: the loop tightens and takes colour
//        .done() ────────────────► the loop turns to dots under a Done label, then it leaves
//        .remove() ──────────────► gone at once
//
// The shape values are the design pen's defaults, in CSS pixels and degrees.
const PEN = {
  overshoot: 34,   // ° the loop runs past where it started
  grow: 0.08,      // share the loop opens over one turn
  lean: -3,        // ° tilt
  squareness: 2.6, // superellipse exponent: 2 is an ellipse, higher hugs a rounded control
  padX: 14,        // px between the control and its loop, sideways
  padY: 12,        // px between the control and its loop, above and below
  reach: 110,      // px from the control at which the pointer starts to count as near
  linger: 900,     // ms the finished mark stays before it leaves
  leave: 450,      // ms it takes to fade
};
const START = -2.55; // radians: the pen touches down at the upper left

/// The loop as an SVG path around the origin, for a control `rx` by `ry` from centre to loop.
function loop(rx, ry, steps = 96) {
  const sweep = Math.PI * 2 + (PEN.overshoot * Math.PI) / 180, tilt = (PEN.lean * Math.PI) / 180;
  const points = [];
  for (let i = 0; i <= steps; i++) {
    const f = i / steps, angle = START + sweep * f, scale = 1 - PEN.grow / 2 + PEN.grow * f;
    const c = Math.cos(angle), s = Math.sin(angle);
    const x = rx * scale * Math.sign(c) * Math.abs(c) ** (2 / PEN.squareness);
    const y = ry * scale * Math.sign(s) * Math.abs(s) ** (2 / PEN.squareness);
    points.push(`${(x * Math.cos(tilt) - y * Math.sin(tilt)).toFixed(1)} ${(x * Math.sin(tilt) + y * Math.cos(tilt)).toFixed(1)}`);
  }
  return `M${points.join('L')}`;
}

/// Draws the pen's loop around `target`. `surface` is the positioned box the mark is laid over.
export function circle(target, surface = target.offsetParent) {
  const mark = document.createElement('div');
  mark.className = 'pen';
  mark.setAttribute('aria-hidden', 'true');
  mark.innerHTML = '<svg><path pathLength="1"></path></svg><span class="pen__label">Done</span>';
  const svg = mark.firstChild;

  const place = () => {
    const box = target.getBoundingClientRect(), home = surface.getBoundingClientRect();
    const rx = box.width / 2 + PEN.padX, ry = box.height / 2 + PEN.padY;
    Object.assign(mark.style, { left: `${box.left - home.left - PEN.padX}px`, top: `${box.top - home.top - PEN.padY}px`, width: `${rx * 2}px`, height: `${ry * 2}px` });
    svg.setAttribute('viewBox', `${-rx} ${-ry} ${rx * 2} ${ry * 2}`);
    svg.firstChild.setAttribute('d', loop(rx, ry));
  };
  const near = (amount) => mark.style.setProperty('--near', amount.toFixed(2));
  const feel = (event) => {
    const box = target.getBoundingClientRect();
    const away = Math.hypot(Math.max(box.left - event.clientX, 0, event.clientX - box.right), Math.max(box.top - event.clientY, 0, event.clientY - box.bottom));
    near(Math.max(0, 1 - away / PEN.reach));
  };
  const focused = () => near(1), blurred = () => near(0);

  let timers = [];
  const remove = () => {
    timers.forEach(clearTimeout);
    removeEventListener('pointermove', feel);
    removeEventListener('resize', place);
    target.removeEventListener('focus', focused);
    target.removeEventListener('blur', blurred);
    mark.remove();
  };

  surface.append(mark);
  place();
  addEventListener('pointermove', feel, { passive: true });
  addEventListener('resize', place);
  target.addEventListener('focus', focused);
  target.addEventListener('blur', blurred);
  mark.getBoundingClientRect(); // the undrawn loop is laid out first, so the stroke has somewhere to start from
  mark.dataset.drawn = '';

  return {
    remove,
    done() {
      removeEventListener('pointermove', feel);
      near(0);
      mark.dataset.done = '';
      timers = [setTimeout(() => { mark.dataset.gone = ''; }, PEN.linger), setTimeout(remove, PEN.linger + PEN.leave)];
    },
  };
}
