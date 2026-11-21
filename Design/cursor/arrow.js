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
const tipCenter = centerOffset(foot, tip, shoulder);
const tipAxis = direction(tip, tipCenter);

function geometry(radius) {
  const r = radius * units / arrowSize;
  // Fillet centre − radius along its bisector = the front of the cap. Place that point at (0,0).
  const ax = (tipAxis[0] - tipCenter[0]) * r;
  const ay = (tipAxis[1] - tipCenter[1]) * r;
  const widthLoss = shoulderLoss + tipCenter[0] - 1;
  const heightLoss = footLoss + tipCenter[1] - 1;
  const expansion = 1 + Math.min(widthLoss, heightLoss) * r / units;
  const [b, c, d] = [shoulder, elbow, foot].map(([x, y]) => [x * expansion + ax, y * expansion + ay]);
  const face = new Path2D();
  // Start on a straight flank so the closing segment also meets the tip fillet tangentially.
  face.moveTo((ax + b[0]) / 2, (ay + b[1]) / 2);
  face.arcTo(...b, ...c, r);
  face.arcTo(...c, ...d, r * 1.3);
  face.arcTo(...d, ax, ay, r);
  face.arcTo(ax, ay, ...b, r);
  face.closePath();

  return face;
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
  const light = document.createElement('canvas');
  const lightCtx = light.getContext('2d');
  const face = geometry(3.5);
  return function draw(settings, size, phase) {
    const { colors, finish } = settings;
    const scale = size / units;
    const paintSize = units + 2 * padding;
    const cssSize = paintSize * scale;
    const pixels = Math.round(cssSize * (window.devicePixelRatio || 1));
    if (canvas.width !== pixels || canvas.height !== pixels) {
      canvas.width = canvas.height = pixels;
    }
    canvas.style.width = canvas.style.height = cssSize + 'px';
    // CSS positions the actual (0,0) at the target; the surrounding five units are for optical shadows.
    canvas.style.setProperty('--inset', -padding * scale + 'px');
    const density = pixels / paintSize;
    ctx.resetTransform();
    ctx.clearRect(0, 0, pixels, pixels);
    ctx.setTransform(density, 0, 0, density, padding * density, padding * density);
    const broadLight = Math.sin(phase * Math.PI);
    ctx.fillStyle = '#16191d';
    ctx.save();
    ctx.shadowColor = 'rgba(0,0,0,.62)';
    ctx.shadowBlur = 1.45 * density;
    ctx.shadowOffsetY = .8 * density;
    ctx.fill(face);
    ctx.restore();

    // Base → face color or traveling band → inside contrast rim.
    ctx.save();
    ctx.clip(face);
    if (finish === 'full') {
      ctx.fillStyle = gradient(ctx, [1, 1], [19, 18], paletteStops(colors));
      ctx.fillRect(-padding, -padding, paintSize, paintSize);
    }
    if (finish === 'sweep' && phase > 0 && phase < 1) {
      // Color varies across the band; a separate soft mask moves up the pointing axis.
      // Keeping these axes independent gives a moving reflection across a single continuous surface.
      if (light.width !== pixels || light.height !== pixels) light.width = light.height = pixels;
      lightCtx.setTransform(density, 0, 0, density, padding * density, padding * density);
      lightCtx.globalCompositeOperation = 'source-over';
      lightCtx.fillStyle = gradient(lightCtx, [1, 16], [18, 6], paletteStops([...colors].reverse()));
      lightCtx.fillRect(-padding, -padding, paintSize, paintSize);
      const center = 23 - 26 * phase;
      lightCtx.globalCompositeOperation = 'destination-in';
      lightCtx.fillStyle = gradient(lightCtx, [center - 5.5, center - 5.5], [center + 5.5, center + 5.5],
        [[0, '#0000'], [.18, '#0002'], [.38, '#000c'], [.55, '#000'], [.72, '#000c'], [1, '#0000']]);
      lightCtx.fillRect(-padding, -padding, paintSize, paintSize);
      ctx.globalAlpha = Math.min(1, broadLight * 1.65);
      ctx.drawImage(light, -padding, -padding, paintSize, paintSize);
      ctx.globalAlpha = 1;
    }
    ctx.lineJoin = 'round';
    ctx.lineWidth = 1.55;
    ctx.strokeStyle = '#fff';
    ctx.stroke(face);
    ctx.restore();
  };
}
