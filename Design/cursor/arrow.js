// All angles and fillets belong to the arrow. The renderer paints the same path at 1×, 4× and specimen size.
export const arrowSize = 22;
const units = 24;
const padding = 5;
const tip = [0, 0], shoulder = [24, 12.7], elbow = [11.8, 14.8], foot = [4.1, 24];

function direction(from, to) {
  const dx = to[0] - from[0], dy = to[1] - from[1];
  const length = Math.hypot(dx, dy);
  return [dx / length, dy / length];
}

// A circular fillet touches both flanks. Its centre shifts inward by this vector per unit of radius.
function centerOffset(before, corner, after) {
  const a = direction(corner, before), b = direction(corner, after);
  const sine = Math.abs(a[0] * b[1] - a[1] * b[0]);
  return [(a[0] + b[0]) / sine, (a[1] + b[1]) / sine];
}
const shoulderLoss = -centerOffset(tip, shoulder, elbow)[0] - 1;
const footLoss = -centerOffset(elbow, foot, tip)[1] - 1;

function geometry(radius) {
  const r = radius * units / arrowSize;
  // Compensate the outer fillets so changing softness preserves a 22 pt major dimension.
  const expansion = 1 + Math.min(shoulderLoss, footLoss) * r / units;
  const [bx, by] = shoulder.map(value => value * expansion);
  const [cx, cy] = elbow.map(value => value * expansion);
  const [dx, dy] = foot.map(value => value * expansion);
  const face = new Path2D();
  face.moveTo(...tip);
  face.arcTo(bx, by, cx, cy, r);
  face.arcTo(cx, cy, dx, dy, r * 1.3);
  face.arcTo(dx, dy, ...tip, r);
  face.closePath();

  // Only the two rear flanks catch colored light. Their middle portion is tangent to the face.
  const heel = new Path2D();
  heel.moveTo(bx, by);
  heel.arcTo(cx, cy, dx, dy, r * 1.3);
  heel.lineTo(dx, dy);
  return { face, heel };
}

function gradient(ctx, from, to, stops) {
  const fill = ctx.createLinearGradient(...from, ...to);
  for (const [offset, color] of stops) fill.addColorStop(offset, color);
  return fill;
}

function paletteStops(colors) {
  return colors.map((color, index) => [index / (colors.length - 1), color]);
}

export function makeArrow(canvas) {
  const ctx = canvas.getContext('2d');
  let previousRadius, paths;
  return function draw(settings, size, phase) {
    const { colors, finish, radius, border } = settings;
    if (previousRadius !== radius) {
      paths = geometry(radius);
      previousRadius = radius;
    }
    const { face, heel } = paths;
    const scale = size / units;
    const cssSize = (units + 2 * padding) * scale;
    const pixels = Math.round(cssSize * (window.devicePixelRatio || 1));
    if (canvas.width !== pixels || canvas.height !== pixels) {
      canvas.width = canvas.height = pixels;
    }
    canvas.style.width = canvas.style.height = cssSize + 'px';
    // CSS positions the actual (0,0) at the target; the surrounding five units are for optical shadows.
    canvas.style.setProperty('--inset', -padding * scale + 'px');
    const density = pixels / (units + 2 * padding);
    ctx.resetTransform();
    ctx.clearRect(0, 0, pixels, pixels);
    ctx.setTransform(density, 0, 0, density, padding * density, padding * density);
    const depth = settings.depth / 100, glow = settings.glow / 100;
    const broadLight = Math.sin(phase * Math.PI);
    const last = colors.length - 1;
    const graphite = border === 'off' ? ['#72767a', '#53585e', '#393e43'] : ['#33373d', '#16191d', '#090b0e'];
    ctx.fillStyle = gradient(ctx, [0, 0], [18, 20], paletteStops(graphite));
    ctx.save();
    ctx.shadowColor = 'rgba(0,0,0,.62)';
    ctx.shadowBlur = 1.45 * density;
    ctx.shadowOffsetY = .8 * density;
    ctx.fill(face);
    ctx.restore();

    // Base → face color or traveling band → optical depth → heel light → inside contrast rim.
    ctx.save();
    ctx.clip(face);
    if (finish === 'full') {
      ctx.fillStyle = gradient(ctx, [1, 1], [19, 18], paletteStops(colors));
      ctx.fillRect(0, 0, units, units);
    }
    if (finish === 'sweep') {
      const center = 23 - 26 * phase;
      const stops = [[0, colors[last] + '00'], [.18, colors[last] + '6a'], [.36, colors[last]],
        [.51, colors[Math.round(last * .65)]], [.66, colors[1]], [.77, colors[0]], [1, colors[0] + '00']];
      ctx.globalAlpha = Math.min(1, broadLight * 1.65);
      ctx.fillStyle = gradient(ctx, [center - 6.8, center - 6.8], [center + 6.8, center + 6.8], stops);
      ctx.fillRect(0, 0, units, units);
      ctx.globalAlpha = 1;
    }
    if (depth > 0) {
      // The lit shoulder and dark underside stay attached to the face during a pointing gesture.
      const specular = ctx.createRadialGradient(4, .5, 0, 5, 1, 22);
      specular.addColorStop(0, 'rgba(255,255,255,' + .64 * depth + ')');
      specular.addColorStop(.55, 'rgba(255,255,255,' + .06 * depth + ')');
      specular.addColorStop(1, 'rgba(255,255,255,0)');
      ctx.fillStyle = specular;
      ctx.fillRect(0, 0, units, units);
      ctx.strokeStyle = gradient(ctx, [4, 3], [14, 20], [[0, '#fff9'], [.46, '#fff1'], [1, '#000a']]);
      ctx.globalAlpha = depth;
      ctx.lineWidth = 3.4;
      ctx.stroke(face);
      ctx.globalAlpha = 1;
    }

    const edgeInk = gradient(ctx, [22, 10], [7, 22], [[0, colors[0] + '00'], [.19, colors[0]],
      [.43, colors[1]], [.68, colors[Math.round(last * .65)]], [.86, colors[last]], [1, colors[last] + '00']]);
    ctx.strokeStyle = edgeInk;
    ctx.globalAlpha = finish === 'full' ? .36 : 1;
    ctx.lineWidth = (border === 'dual' ? 4.6 : 3.2) + broadLight * .95;
    if (glow > 0) {
      ctx.save();
      ctx.shadowColor = colors[Math.round(last / 2)];
      ctx.shadowBlur = (1 + glow * 4) * density;
      ctx.globalAlpha = glow;
      ctx.lineWidth += glow * 3.2;
      ctx.stroke(heel);
      ctx.restore();
    }
    ctx.stroke(heel);
    ctx.globalAlpha = 1;
    if (border !== 'off') {
      ctx.lineJoin = 'round';
      if (border === 'dual') {
        ctx.strokeStyle = '#191b20';
        ctx.lineWidth = 3.9;
        ctx.stroke(face);
      }
      ctx.lineWidth = border === 'dual' ? 1.9 : 1.55;
      ctx.strokeStyle = '#f4f3ee';
      ctx.stroke(face);
    }
    ctx.restore();
  };
}
