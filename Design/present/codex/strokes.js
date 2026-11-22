// All coordinates are sheet-local CSS pixels. Ink can be lifted in place by
// changing its thickness while keeping the stroke's centerline stationary.
const clamp = (n) => Math.max(0, Math.min(1, n));
function ease(n) {
  const t = clamp(n);
  return t * t * (3 - 2 * t);
}

function polygon(ctx, color, points) {
  ctx.fillStyle = color;
  ctx.beginPath();
  ctx.moveTo(...points[0]);
  for (const point of points.slice(1)) ctx.lineTo(...point);
  ctx.closePath();
  ctx.fill();
}

function splitRing(ctx, ring, progress, color, weight = 1) {
  if (progress <= 0 || weight <= 0) return;
  ctx.save();
  ctx.translate(ring.x, ring.y);
  ctx.rotate(-0.07);
  for (const side of [0, Math.PI]) {
    const outside = [];
    const inside = [];
    for (let i = 0; i <= 52; i++) {
      const u = i / 52;
      const angle = side + (u * 2 - 1) * 1.39 * progress;
      const c = Math.cos(angle), s = Math.sin(angle);
      const x = ring.rx * c, y = ring.ry * s;
      const nx = c / ring.rx, ny = s / ring.ry;
      const radius = 1.95 * weight * Math.pow(Math.sin(Math.PI * u), 0.75);
      const scale = radius / Math.hypot(nx, ny);
      outside.push([x + nx * scale, y + ny * scale]);
      inside.push([x - nx * scale, y - ny * scale]);
    }
    polygon(ctx, color, outside.concat(inside.reverse()));
  }
  ctx.restore();
}

function paperWindow(ctx, geometry, progress, colors) {
  if (progress <= 0) return;
  const { width, height, frame } = geometry;
  const left = frame.x * progress, top = frame.y * progress;
  const right = width + (frame.right - width) * progress;
  const bottom = height + (frame.bottom - height) * progress;
  ctx.save();
  ctx.beginPath();
  ctx.rect(0, 0, width, height);
  ctx.rect(left, top, right - left, bottom - top);
  ctx.clip('evenodd');
  ctx.globalAlpha = (colors.dark ? 0.45 : 0.15) * progress;
  ctx.fillStyle = colors.veil;
  ctx.fillRect(0, 0, width, height);
  ctx.globalAlpha = (colors.dark ? 0.16 : 0.12) * progress;
  ctx.strokeStyle = colors.pen;
  ctx.lineWidth = 0.8;
  ctx.beginPath();
  for (let x = -height; x < width; x += 7) {
    ctx.moveTo(x, height);
    ctx.lineTo(x + height, 0);
  }
  ctx.stroke();
  ctx.restore();
}

function foldedArrow(ctx, route, progress, colors, weight = 1) {
  if (progress <= 0 || weight <= 0) return;
  const { start, bend, end } = route;
  const head = Math.min(10, (bend - end.x) * 0.46);
  const corners = [start, { x: bend, y: start.y }, { x: bend, y: end.y }, { x: end.x + head, y: end.y }];
  const lengths = [bend - start.x, end.y - start.y, bend - end.x - head];
  const shaftLength = lengths.reduce((a, b) => a + b, 0);
  let remaining = (shaftLength + head) * progress;
  const half = 2.1 * weight;
  ctx.save();
  ctx.lineWidth = half * 2;
  ctx.lineCap = 'butt';
  for (let i = 0; i < lengths.length && remaining > 0; i++) {
    const a = corners[i], b = corners[i + 1];
    const fraction = clamp(remaining / lengths[i]);
    ctx.strokeStyle = i === 1 ? colors.fold : colors.pen;
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(a.x + (b.x - a.x) * fraction, a.y + (b.y - a.y) * fraction);
    ctx.stroke();
    remaining -= lengths[i];
    if (remaining > 0 && i < 2) {
      const sign = i === 0 ? -1 : 1;
      polygon(ctx, colors.pen, [
        [bend - half, b.y + sign * half], [bend + half, b.y + sign * half], [bend + half, b.y - sign * half],
      ]);
    }
  }
  if (remaining > 0) {
    const opened = clamp(remaining / head);
    const base = end.x + head, tip = base - head * opened;
    const wing = 5.7 * weight * opened;
    polygon(ctx, colors.pen, [[base, end.y - wing], [tip, end.y], [base, end.y]]);
    polygon(ctx, colors.fold, [[base, end.y], [tip, end.y], [base, end.y + wing]]);
  }
  ctx.restore();
}

function plumbPoint(ctx, point, progress, colors) {
  if (progress <= 0) return;
  const anchor = point.y - point.drop;
  const tip = anchor + point.drop * progress;
  const kite = Math.min(11, point.drop * 0.42) * progress;
  ctx.strokeStyle = colors.pen;
  ctx.lineWidth = 1.25;
  ctx.beginPath();
  ctx.moveTo(point.x - 4, anchor);
  ctx.lineTo(point.x + 4, anchor);
  ctx.moveTo(point.x, anchor);
  ctx.lineTo(point.x, tip - kite / 2);
  ctx.stroke();
  polygon(ctx, colors.fold, [[point.x, tip - kite], [point.x - kite * 0.39, tip - kite * 0.62], [point.x, tip]]);
  polygon(ctx, colors.pen, [[point.x, tip - kite], [point.x + kite * 0.39, tip - kite * 0.62], [point.x, tip]]);
}

function marginBracket(ctx, bracket, progress, focus, colors) {
  if (progress <= 0) return;
  const { x, lines, pad } = bracket;
  const top = lines[0] - pad, bottom = lines.at(-1) + pad;
  const end = top + (bottom - top) * progress;
  ctx.strokeStyle = colors.pen;
  ctx.lineWidth = 1.65;
  ctx.lineJoin = 'round';
  ctx.beginPath();
  ctx.moveTo(x + 5, top);
  ctx.lineTo(x, top);
  ctx.lineTo(x, end);
  if (progress >= 0.98) ctx.lineTo(x + 5, end);
  ctx.stroke();
  if (focus <= end) {
    polygon(ctx, colors.pen, [[x, focus - 3.3], [x + 7.5, focus - 1.2], [x + 7.5, focus + 1.2], [x, focus + 3.3]]);
  }
}

// Score time → current narration cue → local stroke phase → static rest.
// Only a new cue moves the bracket's tab or lifts the two existing marks.
export function paintStroke(ctx, id, geometry, colors, time, cue, sinceCue, reduced) {
  const enter = (duration) => reduced ? 1 : ease(time / duration);
  switch (id) {
    case 'ring':
      splitRing(ctx, geometry.ring, enter(0.62), colors.pen);
      break;
    case 'frame':
      paperWindow(ctx, geometry, enter(0.58), colors);
      break;
    case 'arrow':
      foldedArrow(ctx, geometry.route, enter(0.92), colors);
      break;
    case 'point':
      plumbPoint(ctx, geometry.point, enter(0.52), colors);
      break;
    case 'clear': {
      const weight = cue === 0 ? 1 : reduced ? 0 : 1 - ease(sinceCue / 0.22);
      if (weight === 0) break;
      ctx.save();
      ctx.globalAlpha = Math.sqrt(weight);
      splitRing(ctx, geometry.ring, 1, colors.pen, weight);
      foldedArrow(ctx, geometry.route, 1, colors, weight);
      ctx.restore();
      break;
    }
    case 'bracket': {
      const { lines } = geometry.bracket;
      const previous = lines[Math.max(0, cue - 1)];
      const focus = previous + (lines[cue] - previous) * (reduced ? 1 : ease(sinceCue / 0.22));
      marginBracket(ctx, geometry.bracket, enter(0.42), focus, colors);
      break;
    }
  }
}

export function paintSwatch(ctx, id, width, height, colors) {
  const w = width, h = height;
  const geometry = {
    width: w, height: h,
    ring: { x: w * 0.50, y: h * 0.50, rx: w * 0.30, ry: h * 0.31 },
    frame: { x: w * 0.18, y: h * 0.27, right: w * 0.83, bottom: h * 0.75 },
    route: { start: { x: w * 0.16, y: h * 0.23 }, bend: w * 0.81, end: { x: w * 0.25, y: h * 0.75 } },
    point: { x: w * 0.50, y: h * 0.88, drop: h * 0.74 },
    bracket: { x: w * 0.43, lines: [h * 0.24, h * 0.50, h * 0.76], pad: 2 },
  };
  if (id === 'clear') {
    for (let i = 0; i < 3; i++) {
      splitRing(ctx, { x: w * (0.20 + i * 0.30), y: h / 2, rx: w * 0.10, ry: h * 0.22 }, 1, colors.pen, 0.85 - 0.32 * i);
    }
    return;
  }
  paintStroke(ctx, id, geometry, colors, 2, id === 'bracket' ? 1 : 0, 1, true);
}
