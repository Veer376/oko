import { useLayoutEffect, useRef, useState } from 'react';
import { STAGES, lanes, seconds, type Group, type Segment } from './model';

interface TipRow {
  value: string;
  label: string;
  group?: Group;
}

interface TipState {
  title: string;
  rows: TipRow[];
  x: number;
  y: number;
}

function ticks(max: number, target = 6): { step: number; list: number[]; top: number } {
  const safeMax = Math.max(max, 0.001);
  const raw = safeMax / target;
  const mag = 10 ** Math.floor(Math.log10(raw));
  const step = [1, 2, 2.5, 5, 10].map(m => m * mag).find(st => st >= raw) ?? mag * 10;
  const list: number[] = [];
  for (let v = 0; ; v += step) {
    list.push(+v.toFixed(10));
    if (v >= safeMax - step * 1e-6) break;
  }
  return { step, list, top: list[list.length - 1] };
}

function FloatingTip({ tip }: { tip: TipState | null }) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ x: number; y: number } | null>(null);
  useLayoutEffect(() => {
    if (!tip || !ref.current) { setPos(null); return; }
    const w = ref.current.offsetWidth;
    const h = ref.current.offsetHeight;
    let x = tip.x - w / 2;
    let y = tip.y - h - 10;
    if (y < 8) y = tip.y + 34;
    x = Math.max(8, Math.min(x, window.innerWidth - w - 8));
    setPos({ x: Math.round(x), y: Math.round(y) });
  }, [tip]);
  if (!tip) return null;
  return <div ref={ref} className="obs-tip" role="tooltip"
    style={{ translate: pos ? `${pos.x}px ${pos.y}px` : '-9999px -9999px' }}>
    <div className="obs-tip__title">{tip.title}</div>
    {tip.rows.map((r, i) => <div className="obs-tip__row" key={i}>
      {r.group && <span className="obs-tip__key" data-g={r.group} />}
      <strong>{r.value}</strong>
      <span>{r.label}</span>
    </div>)}
  </div>;
}

export function Timeline({ segs, from, to, marks, selected, onSelect, usualOf }: {
  segs: Segment[];
  from: number;
  to: number;
  marks: { at: number; label: string }[];
  selected: Segment | null;
  onSelect: (seg: Segment) => void;
  usualOf: (seg: Segment) => number | null;
}) {
  const containerRef = useRef<HTMLDivElement>(null);
  const [tip, setTip] = useState<TipState | null>(null);
  const span = Math.max(1, to - from);
  const axis = ticks(span / 1_000, 6);
  const topMS = axis.top * 1_000;
  const laneNames = lanes(segs.filter(s => s.end > from));

  const scale = (ms: number) => `${((Math.max(ms, from) - from) / topMS) * 100}%`;
  const width = (a: number, b: number) => `${((Math.min(b, from + topMS) - Math.max(a, from)) / topMS) * 100}%`;

  // Fit labels inside segments that are wide enough; narrower segments still carry tooltips.
  useLayoutEffect(() => {
    const el = containerRef.current;
    if (!el) return;
    const fit = () => {
      el.querySelectorAll<HTMLButtonElement>('.obs-seg-bar').forEach(btn => {
        const label = btn.firstElementChild as HTMLElement | null;
        if (label) btn.classList.toggle('is-labelled', label.scrollWidth + 12 <= btn.clientWidth);
      });
    };
    fit();
    const ro = new ResizeObserver(fit);
    ro.observe(el);
    return () => ro.disconnect();
  }, [segs, from, to]);

  const showTipFor = (el: HTMLElement, seg: Segment) => {
    const st = STAGES[seg.stage];
    const dur = seg.end - seg.start;
    const u = usualOf(seg);
    const rect = el.getBoundingClientRect();
    setTip({
      title: `${seg.lane} · ${st.label}`,
      rows: [
        { value: seconds(dur), label: `${seconds(seg.start - from)} → ${seconds(seg.end - from)}`, group: st.group },
        ...(u != null ? [{ value: seconds(u), label: 'usual' }] : []),
      ],
      x: rect.left + rect.width / 2,
      y: rect.top,
    });
  };

  return <>
    <div className="obs-tl" ref={containerRef}>
      <div className="obs-tl__head">
        <div />
        <div className="obs-tl__axis" aria-hidden="true">
          {axis.list.map(v => <span key={v} style={{ left: `${(v / axis.top) * 100}%` }}>{v} s</span>)}
        </div>
      </div>
      <div className="obs-tl__body">
        <div className="obs-tl__plot" aria-hidden="true">
          <div className="obs-tl__grid">
            {axis.list.map(v => <span key={v} style={{ left: `${(v / axis.top) * 100}%` }} />)}
          </div>
          {marks.filter(m => m.at >= from && m.at <= from + topMS).map((m, i) =>
            <div className="obs-tl__mark" key={i} style={{ left: scale(m.at) }}>
              <span>{m.label}</span>
            </div>
          )}
        </div>
        {laneNames.map(lane => <div className="obs-tl__row" key={lane}>
          <div className="obs-tl__lane" title={lane}>{lane}</div>
          <div className="obs-tl__track">
            {segs.filter(s => s.lane === lane && s.end > from).map((seg, idx) => {
              const st = STAGES[seg.stage];
              const dur = seg.end - seg.start;
              const isSelected = selected != null && selected.lane === seg.lane &&
                selected.stage === seg.stage && selected.start === seg.start;
              return <button
                key={`${seg.stage}-${seg.start}-${idx}`}
                type="button"
                className={`obs-seg-bar${seg.overlap ? ' is-overlap' : ''}${isSelected ? ' is-selected' : ''}`}
                data-g={st.group}
                style={{ left: scale(seg.start), width: width(seg.start, seg.end) }}
                aria-label={`${lane}: ${st.label}, ${seconds(dur)}`}
                aria-pressed={isSelected}
                onClick={() => onSelect(seg)}
                onPointerEnter={e => showTipFor(e.currentTarget, seg)}
                onFocus={e => showTipFor(e.currentTarget, seg)}
                onPointerLeave={() => setTip(null)}
                onBlur={() => setTip(null)}
              >
                <span className="obs-seg-bar__label">{st.label}</span>
              </button>;
            })}
          </div>
        </div>)}
      </div>
    </div>
    <FloatingTip tip={tip} />
  </>;
}

export function SegmentedBar({ parts, title }: {
  parts: { value: number; label: string; group: Group }[];
  title: string;
}) {
  const [tip, setTip] = useState<TipState | null>(null);
  const total = parts.reduce((sum, p) => sum + p.value, 0) || 1;
  if (!parts.length) return null;
  const showTipFor = (el: HTMLElement, p: { value: number; label: string; group: Group }) => {
    const rect = el.getBoundingClientRect();
    setTip({
      title,
      rows: [{ value: seconds(p.value), label: `${p.label} · ${Math.round((p.value / total) * 100)}%`, group: p.group }],
      x: rect.left + rect.width / 2,
      y: rect.top,
    });
  };
  return <>
    <div className="obs-sbar" role="img"
      aria-label={`${title}: ${parts.map(p => `${p.label} ${seconds(p.value)}`).join(', ')}`}>
      {parts.map((p, i) => <div
        key={`${p.label}-${i}`}
        className="obs-sbar__part"
        data-g={p.group}
        tabIndex={0}
        style={{ flex: `${p.value} 1 0` }}
        onPointerEnter={e => showTipFor(e.currentTarget, p)}
        onFocus={e => showTipFor(e.currentTarget, p)}
        onPointerLeave={() => setTip(null)}
        onBlur={() => setTip(null)}
      />)}
    </div>
    <FloatingTip tip={tip} />
  </>;
}
