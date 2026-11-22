// UI elements supply the meaning of each mark. Their live boxes supply its
// coordinates, so a font change, narrow window or new pane can move the target.
export function measureWindow(canvas, mode) {
  const area = canvas.getBoundingClientRect();
  const scale = window.devicePixelRatio || 1;
  const wide = Math.max(1, Math.round(area.width * scale));
  const high = Math.max(1, Math.round(area.height * scale));
  if (canvas.width !== wide) canvas.width = wide;
  if (canvas.height !== high) canvas.height = high;
  const ctx = canvas.getContext('2d');
  ctx.setTransform(wide / area.width, 0, 0, high / area.height, 0, 0);
  function box(selector) {
    const r = document.querySelector(selector).getBoundingClientRect();
    return { x: r.x - area.x, y: r.y - area.y, w: r.width, h: r.height };
  }
  let targets;
  switch (mode) {
    case 'row': targets = { word: box('#signed'), action: box('#signed-action') }; break;
    case 'compare': targets = { before: box('#before'), after: box('#after') }; break;
    case 'sound': targets = { row: box('#open-input'), label: box('#open-input > span'), arrow: box('#open-input b') }; break;
    case 'devices': targets = { row: box('#studio-mic'), radio: box('#studio-mic i') }; break;
  }
  const style = getComputedStyle(canvas);
  return {
    ctx, w: area.width, h: area.height, targets,
    ink: style.getPropertyValue('--stroke').trim(), ghost: style.getPropertyValue('--ghost').trim(),
    light: style.getPropertyValue('--light').trim(), edge: style.getPropertyValue('--edge').trim(),
  };
}
