import { useEffect, useMemo, useRef, useState } from 'react';
import type { TurnList, TurnOutcome, TurnRecord, TurnSource } from '../types';
import { WhyChip, inPeriod, type PeriodId } from './TurnsList';
import {
  GROUPS, PRICING, buildMarkers, bytes, chips, dollars, niceTicks, overviewDaily, overviewSpend,
  overviewSummary, overviewTimeByKind, percent, plural, seconds, shape, turnCost, usualTimes, when,
  type BuildMarker, type DailyPoint, type Group, type Tone,
} from './model';

interface TipState {
  x: number;
  y: number;
  title: string;
  rows: { value: string; label: string; group?: Group }[];
}

function useContainerWidth() {
  const ref = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(0);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const update = () => {
      const w = Math.round(el.getBoundingClientRect().width);
      if (w > 0) setWidth(w);
    };
    update();
    const ro = new ResizeObserver(update);
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  return { ref, width };
}

function shorten(text: string, max = 26): string {
  return text.length > max ? `${text.slice(0, max - 1).trimEnd()}…` : text;
}

function Tip({ tip }: { tip: TipState | null }) {
  if (!tip) return null;
  const maxLeft = typeof window !== 'undefined' ? window.innerWidth - 310 : 800;
  const left = Math.max(8, Math.min(tip.x, maxLeft));
  const top = Math.max(8, tip.y);
  return (
    <div className="obs-tip" role="tooltip" style={{ transform: `translate(${Math.round(left)}px, ${Math.round(top)}px)` }}>
      <div className="obs-tip__title">{tip.title}</div>
      {tip.rows.map((r, i) => (
        <div className="obs-tip__row" key={i}>
          {r.group && <span className="obs-tip__key" data-g={r.group} />}
          <strong>{r.value}</strong>
          <span>{r.label}</span>
        </div>
      ))}
    </div>
  );
}

interface ScatterPoint {
  id: string;
  x: number;
  y: number;
  outcome: TurnOutcome;
  title: string;
  short: string;
  chips: string[];
}

function ScatterChart({
  points, xLabel, onOpen, onTip,
}: {
  points: ScatterPoint[];
  xLabel: string;
  onOpen: (id: string) => void;
  onTip: (tip: TipState | null) => void;
}) {
  const { ref, width } = useContainerWidth();
  const W = Math.max(280, width || 640);
  const H = 300;
  const m = { l: 54, r: 18, t: 18, b: 38 };

  const xs = useMemo(() => niceTicks(Math.max(...points.map(p => p.x), 1_000) / 1_000, W < 520 ? 4 : 6), [points, W]);
  const ys = useMemo(() => niceTicks(Math.max(...points.map(p => p.y), 0.001), 4), [points]);

  const X = (ms: number) => m.l + (ms / 1_000 / xs.top) * (W - m.l - m.r);
  const Y = (cost: number) => H - m.b - (cost / ys.top) * (H - m.t - m.b);

  // Label the five slowest and five costliest turns, deduplicated.
  const labelled = useMemo(() => {
    const slowest = [...points].sort((a, b) => b.x - a.x).slice(0, 5);
    const costliest = [...points].sort((a, b) => b.y - a.y).slice(0, 5);
    const seen = new Map<string, ScatterPoint>();
    for (const p of [...slowest, ...costliest]) {
      if (!seen.has(p.id)) seen.set(p.id, p);
    }
    return [...seen.values()];
  }, [points]);

  const placedLabels = useMemo(() => {
    const placed: { id: string; x: number; y: number; anchor: 'start' | 'end'; text: string }[] = [];
    for (const p of labelled) {
      const px = X(p.x);
      let py = Y(p.y) + 4;
      const anchor: 'start' | 'end' = px + 140 > W - m.r ? 'end' : 'start';
      const lx = anchor === 'end' ? px - 9 : px + 9;
      while (placed.some(q => Math.abs(q.y - py) < 14 && Math.abs(q.x - lx) < 130)) {
        py += 14;
      }
      py = Math.max(m.t + 10, Math.min(H - m.b - 6, py));
      placed.push({ id: p.id, x: lx, y: py, anchor, text: p.short });
    }
    return placed;
  }, [labelled, W, xs, ys]);

  const showPointTip = (target: Element, p: ScatterPoint) => {
    const box = target.getBoundingClientRect();
    onTip({
      x: box.left + box.width / 2 - 120,
      y: box.top - 78,
      title: p.title,
      rows: [
        { value: seconds(p.x), label: xLabel },
        { value: dollars(p.y), label: 'API-equivalent cost' },
        ...p.chips.slice(0, 2).map(c => ({ value: '·', label: c })),
      ],
    });
  };

  return (
    <div className="obs-responsive" ref={ref}>
      <svg
        width={W}
        height={H}
        viewBox={`0 0 ${W} ${H}`}
        className="obs-scatter"
        role="group"
        aria-label={`Every turn, ${xLabel} against cost`}
      >
        {ys.list.map(v => (
          <g key={`y-${v}`}>
            <line className="obs-grid" x1={m.l} x2={W - m.r} y1={Y(v)} y2={Y(v)} />
            <text x={m.l - 8} y={Y(v) + 4} textAnchor="end">
              {v === 0 ? '$0' : `$${v.toFixed(v < 0.01 ? 3 : 2)}`}
            </text>
          </g>
        ))}
        {xs.list.map(v => (
          <text key={`x-${v}`} x={X(v * 1_000)} y={H - m.b + 18} textAnchor="middle">
            {`${v} s`}
          </text>
        ))}
        <line className="obs-axis" x1={m.l} x2={W - m.r} y1={H - m.b} y2={H - m.b} />
        <text className="obs-tag" x={W - m.r} y={H - 4} textAnchor="end">{xLabel}</text>

        {points.map(p => {
          const cx = X(p.x);
          const cy = Y(p.y);
          const dotKind = p.outcome === 'completed' ? 'completed'
            : p.outcome === 'failed' ? 'failed'
            : 'stopped';
          return (
            <g
              key={p.id}
              className="obs-hit"
              tabIndex={0}
              role="link"
              aria-label={`${p.title}: ${seconds(p.x)}, ${dollars(p.y)}`}
              onClick={() => onOpen(p.id)}
              onKeyDown={e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); onOpen(p.id); } }}
              onPointerEnter={e => showPointTip(e.currentTarget, p)}
              onFocus={e => showPointTip(e.currentTarget, p)}
              onPointerLeave={() => onTip(null)}
              onBlur={() => onTip(null)}
            >
              <circle cx={cx} cy={cy} r={12} fill="transparent" />
              {dotKind === 'failed' ? (
                <path className="obs-dot obs-dot--failed" d={`M${cx - 4} ${cy - 4}l8 8m0-8l-8 8`} />
              ) : (
                <circle className={`obs-dot obs-dot--${dotKind}`} cx={cx} cy={cy} r={4.5} />
              )}
            </g>
          );
        })}

        {placedLabels.map(lbl => (
          <text
            key={`lbl-${lbl.id}`}
            className="obs-tag"
            x={lbl.x}
            y={lbl.y}
            textAnchor={lbl.anchor}
            pointerEvents="none"
          >
            {lbl.text}
          </text>
        ))}
      </svg>
    </div>
  );
}

function TrendChart({
  rows, format, markers, label, onTip,
}: {
  rows: (DailyPoint & { v: number | null })[];
  format: (v: number | null, axis?: boolean) => string;
  markers: BuildMarker[];
  label: string;
  onTip: (tip: TipState | null) => void;
}) {
  const { ref, width } = useContainerWidth();
  const [crossX, setCrossX] = useState<number | null>(null);
  const W = Math.max(240, width || 460);
  const H = 152;
  const m = { l: 48, r: 16, t: 16, b: 28 };

  const pts = useMemo(() => rows.filter((r): r is DailyPoint & { v: number } => r.v != null), [rows]);
  const ys = useMemo(() => niceTicks(Math.max(...pts.map(p => p.v), 0.0001) * 1.1, 3), [pts]);
  const t0 = rows[0]?.at ?? 0;
  const t1 = rows[rows.length - 1]?.at ?? t0 + 1;
  const X = (at: number) => m.l + ((at - t0) / Math.max(1, t1 - t0)) * (W - m.l - m.r);
  const Y = (v: number) => H - m.b - (v / ys.top) * (H - m.t - m.b);

  if (!pts.length) {
    return <p className="obs-fine">No {label.toLowerCase()} values recorded in this period.</p>;
  }

  const dPath = pts.map((r, i) => `${i ? 'L' : 'M'}${X(r.at)} ${Y(r.v)}`).join('');
  const last = pts[pts.length - 1];

  const handleMove = (e: React.PointerEvent<SVGRectElement>) => {
    const svg = e.currentTarget.ownerSVGElement;
    if (!svg) return;
    const rect = svg.getBoundingClientRect();
    const px = e.clientX - rect.left;
    const nearest = pts.reduce((best, r) => Math.abs(X(r.at) - px) < Math.abs(X(best.at) - px) ? r : best, pts[0]);
    const nx = X(nearest.at);
    setCrossX(nx);
    onTip({
      x: rect.left + nx - 100,
      y: rect.top + m.t - 58,
      title: new Date(nearest.at).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'short' }),
      rows: [{ value: format(nearest.v), label: `${label} · ${plural(nearest.n, 'turn')}` }],
    });
  };

  return (
    <div className="obs-responsive" ref={ref}>
      <svg
        width={W}
        height={H}
        viewBox={`0 0 ${W} ${H}`}
        className="obs-trend"
        role="img"
        aria-label={`${label}: ${pts.map(r => `${r.day} ${format(r.v)}`).join(', ')}`}
      >
        {ys.list.map(v => (
          <g key={`ty-${v}`}>
            <line className="obs-grid" x1={m.l} x2={W - m.r} y1={Y(v)} y2={Y(v)} />
            <text x={m.l - 6} y={Y(v) + 4} textAnchor="end">{format(v, true)}</text>
          </g>
        ))}
        {rows.map((r, i) => {
          const step = Math.max(1, Math.ceil(rows.length / 7));
          if (i % step !== 0 && i !== rows.length - 1) return null;
          return (
            <text key={r.day} x={X(r.at)} y={H - 8} textAnchor="middle">
              {new Date(r.at).toLocaleDateString('en-GB', { weekday: 'short' })}
            </text>
          );
        })}
        {markers.filter(mk => mk.at >= t0 && mk.at <= t1).map(mk => (
          <g key={`mk-${mk.build}`}>
            <line className="obs-marker" x1={X(mk.at)} x2={X(mk.at)} y1={m.t - 4} y2={H - m.b} />
            <text className="obs-marker-label" x={X(mk.at) - 4} y={m.t + 6} textAnchor="end">
              {mk.label}
            </text>
          </g>
        ))}
        <path className="obs-line" d={dPath} />
        {last && <circle className="obs-end" cx={X(last.at)} cy={Y(last.v)} r={4} />}
        {crossX != null && <line className="obs-cross" x1={crossX} x2={crossX} y1={m.t} y2={H - m.b} />}
        <rect
          x={m.l}
          y={0}
          width={Math.max(1, W - m.l - m.r)}
          height={H - m.b}
          fill="transparent"
          onPointerMove={handleMove}
          onPointerLeave={() => { setCrossX(null); onTip(null); }}
        />
      </svg>
    </div>
  );
}

function BarList({ items, format }: { items: { label: string; value: number }[]; format: (v: number) => string }) {
  const sorted = [...items].filter(i => i.value > 0).sort((a, b) => b.value - a.value);
  if (!sorted.length) return <p className="obs-fine">No recorded values in this period.</p>;
  const max = Math.max(...sorted.map(i => i.value), 1e-9);
  return (
    <ul className="obs-blist">
      {sorted.map(item => (
        <li key={item.label}>
          <span className="obs-blist__label">{item.label}</span>
          <span className="obs-blist__track">
            <span className="obs-blist__bar" style={{ width: `${Math.max(0.8, (item.value / max) * 100)}%` }} />
            <span className="obs-blist__v">{format(item.value)}</span>
          </span>
        </li>
      ))}
    </ul>
  );
}

const SEVERITY: Partial<Record<Tone, number>> = { bad: 5, evidence: 4, slow: 3, wait: 2, cost: 1 };

export function OverviewPage({
  data, questions, hideText, period, source, buildSinceMS, onOpen,
}: {
  data: TurnList;
  questions: Record<string, string>;
  hideText: boolean;
  period: PeriodId;
  source: TurnSource;
  buildSinceMS?: number | null;
  onOpen: (id: string) => void;
}) {
  const [xAxis, setXAxis] = useState<'total' | 'first'>('total');
  const [culpritView, setCulpritView] = useState<'notable' | 'slowest'>('notable');
  const [tip, setTip] = useState<TipState | null>(null);

  const now = Date.parse(data.generatedAt) || Date.now();

  const usual = useMemo(
    () => usualTimes(data.turns.filter(t => t.source === source)),
    [data.turns, source],
  );

  const scoped = useMemo(
    () => data.turns.filter(t => t.source === source && inPeriod(t.at, period, now, buildSinceMS)),
    [data.turns, source, period, now, buildSinceMS],
  );

  const sum = useMemo(() => overviewSummary(scoped), [scoped]);
  const timeByKind = useMemo(() => overviewTimeByKind(scoped), [scoped]);
  const spend = useMemo(() => overviewSpend(scoped), [scoped]);
  const days = useMemo(() => overviewDaily(scoped), [scoped]);
  const markers = useMemo(() => buildMarkers(scoped), [scoped]);

  const withChips = useMemo(
    () => scoped.map(t => ({ turn: t, chips: chips(t, usual), cost: turnCost(t) })),
    [scoped, usual],
  );

  const notableTurns = useMemo(() => (
    withChips
      .filter(x => x.chips.some(c => SEVERITY[c.tone]))
      .map(x => ({
        ...x,
        score: Math.max(...x.chips.map(c => SEVERITY[c.tone] ?? 0)) * 1e6 + (x.turn.totalMS ?? 0),
      }))
      .sort((a, b) => b.score - a.score)
      .slice(0, 6)
  ), [withChips]);

  const slowestTurns = useMemo(() => (
    [...withChips]
      .filter(x => x.turn.totalMS != null)
      .sort((a, b) => (b.turn.totalMS ?? 0) - (a.turn.totalMS ?? 0))
      .slice(0, 5)
  ), [withChips]);

  const questionOf = (t: TurnRecord): string | null => hideText ? null : (questions[t.id] ?? null);
  const titleOf = (t: TurnRecord): string => questionOf(t) ?? `${shape(t)} turn`;

  const xKey = xAxis === 'total' ? 'totalMS' : 'firstWordMS';
  const xLabel = xAxis === 'total' ? 'Whole turn' : 'First word';

  const scatterPoints = useMemo<ScatterPoint[]>(() => (
    withChips
      .filter(x => x.turn[xKey] != null && x.cost.dollars != null)
      .map(x => {
        const q = questionOf(x.turn);
        return {
          id: x.turn.id,
          x: x.turn[xKey]!,
          y: x.cost.dollars!,
          outcome: x.turn.outcome,
          title: titleOf(x.turn),
          short: q ? shorten(q) : when(x.turn.at, now),
          chips: x.chips.map(c => c.text),
        };
      })
  ), [withChips, xKey, hideText, questions, now]);

  const omittedFromScatter = scoped.length - scatterPoints.length;

  const seenGroups = useMemo(
    () => new Set(timeByKind.flatMap(row => row.parts.map(p => p.group))),
    [timeByKind],
  );

  if (!scoped.length) {
    return (
      <div className="obs-card obs-empty">
        <h2>No turns in this period</h2>
        <p>Use Oko, or pick a longer period or another source. The journal keeps up to seven days.</p>
      </div>
    );
  }

  const notDone = [
    sum.stopped && `${sum.stopped} stopped`,
    sum.failed && `${sum.failed} failed`,
    sum.unknown && `${sum.unknown} without an end`,
    sum.missing && `${sum.missing} missing evidence`,
  ].filter(Boolean).join(', ');

  const shownCulprits = culpritView === 'slowest' ? slowestTurns : notableTurns;

  const costValue = sum.cost.dollars == null
    ? 'Unknown'
    : `${sum.cost.partialTurns > 0 ? '≥ ' : ''}${dollars(sum.cost.dollars)}`;
  const costSub = sum.costPerTurn != null
    ? `${dollars(sum.costPerTurn)} a turn, median`
    : sum.cost.unknownTurns > 0
      ? `${plural(sum.cost.unknownTurns, 'turn')} unpriced`
      : 'No priced turns';

  return (
    <>
      <Tip tip={tip} />

      <div className="obs-tiles">
        <div className="obs-tile">
          <span className="obs-tile__label">Turns</span>
          <strong className="obs-tile__value">{sum.turns}</strong>
          <span className="obs-tile__sub">{notDone || 'All completed'}</span>
        </div>
        <div className="obs-tile">
          <span className="obs-tile__label">First word</span>
          <strong className="obs-tile__value">{seconds(sum.firstWord)}</strong>
          <span className="obs-tile__sub">
            {sum.firstWord90 != null ? `Median · 90% within ${seconds(sum.firstWord90)}` : 'Median'}
          </span>
        </div>
        <div className="obs-tile">
          <span className="obs-tile__label">Whole turn</span>
          <strong className="obs-tile__value">{seconds(sum.total)}</strong>
          <span className="obs-tile__sub">
            {sum.total90 != null ? `Median · 90% within ${seconds(sum.total90)}` : 'Median'}
          </span>
        </div>
        <div className="obs-tile">
          <span className="obs-tile__label">API-equivalent cost</span>
          <strong className="obs-tile__value">{costValue}</strong>
          <span className="obs-tile__sub">{costSub}</span>
        </div>
        <div className="obs-tile">
          <span className="obs-tile__label">Input read from cache</span>
          <strong className="obs-tile__value">{percent(sum.cachedShare)}</strong>
          <span className="obs-tile__sub">
            {sum.cachedShare != null ? 'Cached input costs 5% of fresh' : 'Token cache counts unavailable'}
          </span>
        </div>
      </div>

      <section className="obs-card">
        <div className="obs-card__head">
          <div>
            <h2>Worth a look</h2>
            <p className="obs-desc">
              Turns that stand out, and why. A stage counts as slow at more than twice its usual time and at least 0.5 s longer.
            </p>
          </div>
          <div className="obs-seg" role="group" aria-label="Culprits list">
            <button type="button" aria-pressed={culpritView === 'notable'} onClick={() => setCulpritView('notable')}>
              Standing out<span className="obs-n">{notableTurns.length}</span>
            </button>
            <button type="button" aria-pressed={culpritView === 'slowest'} onClick={() => setCulpritView('slowest')}>
              5 slowest
            </button>
          </div>
        </div>
        {shownCulprits.length ? (
          <ul className="obs-worth">
            {shownCulprits.map(({ turn: t, chips: c }) => {
              const q = questionOf(t);
              return (
                <li key={t.id}>
                  <a href={`#/turn/${t.id}`} onClick={e => { e.preventDefault(); onOpen(t.id); }}>
                    <span className="obs-worth__title">
                      <span className={q ? '' : 'obs-faint'}>{titleOf(t)}</span>
                      <span className="obs-worth__meta">{when(t.at, now)} · {seconds(t.totalMS)}</span>
                    </span>
                    <span className="obs-chips">
                      {c.slice(0, 3).map((ch, idx) => <WhyChip key={idx} chip={ch} />)}
                      {!c.length && <span className="obs-faint" style={{ fontSize: 12 }}>Within usual range</span>}
                    </span>
                  </a>
                </li>
              );
            })}
          </ul>
        ) : (
          <p className="obs-desc" style={{ marginTop: 12 }}>Nothing stands out in this period.</p>
        )}
      </section>

      <section className="obs-card">
        <div className="obs-card__head">
          <div>
            <h2>Every turn</h2>
            <p className="obs-desc">
              Time across, API-equivalent cost up. The five slowest and five costliest are named; open any dot.
            </p>
          </div>
          <div className="obs-seg" role="group" aria-label="Time axis">
            <button type="button" aria-pressed={xAxis === 'total'} onClick={() => setXAxis('total')}>
              Whole turn
            </button>
            <button type="button" aria-pressed={xAxis === 'first'} onClick={() => setXAxis('first')}>
              First word
            </button>
          </div>
        </div>
        <ul className="obs-legend">
          <li><span className="obs-shape obs-shape--dot" />Completed</li>
          <li><span className="obs-shape obs-shape--ring" />Stopped</li>
          {scatterPoints.some(p => p.outcome === 'failed') && (
            <li><span className="obs-shape obs-shape--x">×</span>Failed</li>
          )}
        </ul>
        {scatterPoints.length ? (
          <ScatterChart points={scatterPoints} xLabel={xLabel} onOpen={onOpen} onTip={setTip} />
        ) : (
          <p className="obs-fine" style={{ marginTop: 14 }}>
            No turns in this period have both {xLabel.toLowerCase()} timing and a known API-equivalent cost.
          </p>
        )}
        {omittedFromScatter > 0 && scatterPoints.length > 0 && (
          <p className="obs-fine">
            {plural(omittedFromScatter, 'turn')} omitted from the chart (cost or {xLabel.toLowerCase()} timing unknown).
          </p>
        )}
      </section>

      <section className="obs-card">
        <div className="obs-card__head">
          <div>
            <h2>Where the time goes</h2>
            <p className="obs-desc">
              The median of each stage across completed turns. Medians of parts do not add up to the median turn.
            </p>
          </div>
        </div>
        {timeByKind.length ? (
          <>
            <ul className="obs-legend">
              {GROUPS.filter(g => seenGroups.has(g.id)).map(g => (
                <li key={g.id}><span className="obs-swatch" data-g={g.id} />{g.label}</li>
              ))}
            </ul>
            <div className="obs-bars">
              {timeByKind.map(row => {
                const total = row.parts.reduce((acc, p) => acc + p.ms, 0) || 1;
                return (
                  <div className="obs-bars__row" key={row.kind}>
                    <div className="obs-bars__label">
                      {row.label}
                      <span>{plural(row.n, 'turn')}</span>
                    </div>
                    <div
                      className="obs-sbar obs-sbar--tall"
                      role="img"
                      aria-label={`${row.label}: ${row.parts.map(p => `${p.label} ${seconds(p.ms)}`).join(', ')}`}
                    >
                      {row.parts.map(p => {
                        const share = p.ms / total;
                        return (
                          <div
                            key={p.key}
                            className="obs-sbar__part"
                            data-g={p.group}
                            tabIndex={0}
                            style={{ flex: `${p.ms} 1 0` }}
                            onPointerEnter={e => {
                              const box = e.currentTarget.getBoundingClientRect();
                              setTip({
                                x: box.left + box.width / 2 - 100,
                                y: box.top - 58,
                                title: row.label,
                                rows: [{ value: seconds(p.ms), label: `${p.label} · ${Math.round(share * 100)}%`, group: p.group }],
                              });
                            }}
                            onPointerLeave={() => setTip(null)}
                            onBlur={() => setTip(null)}
                          >
                            {share >= 0.12 ? seconds(p.ms) : ''}
                          </div>
                        );
                      })}
                    </div>
                  </div>
                );
              })}
            </div>
          </>
        ) : (
          <p className="obs-fine" style={{ marginTop: 12 }}>No completed turns with stage timings in this period.</p>
        )}
      </section>

      <section className="obs-card">
        <div className="obs-card__head">
          <div>
            <h2>Where the cost goes</h2>
            <p className="obs-desc">
              API-equivalent at OpenAI published rates (checked {PRICING.checkedAt}). Oko’s requests count against your ChatGPT plan, not an API bill.
            </p>
          </div>
        </div>
        <div className="obs-split">
          <div>
            <h3>By token type</h3>
            {spend.pricedCalls > 0 ? (
              <BarList
                items={[
                  { label: 'Fresh input', value: spend.money.fresh },
                  { label: 'Cached input', value: spend.money.cached },
                  { label: 'Cache writes', value: spend.money.cacheWrite },
                  { label: 'Output', value: spend.money.output },
                ]}
                format={dollars}
              />
            ) : (
              <p className="obs-fine">Cost unknown for the model calls in this period.</p>
            )}
            {spend.unpricedCalls > 0 && spend.pricedCalls > 0 && (
              <p className="obs-fine">{plural(spend.unpricedCalls, 'model call')} unpriced (model or tokens unknown).</p>
            )}
          </div>
          <div>
            <h3>What requests carried</h3>
            <BarList
              items={[
                { label: 'Screenshots', value: spend.made.screenshots },
                { label: 'Instructions', value: spend.made.instructions },
                { label: 'Conversation', value: spend.made.history },
                { label: 'Command output', value: spend.made.commandOutput },
                { label: 'Other request', value: spend.made.other },
              ]}
              format={bytes}
            />
            {spend.fallbackCalls > 0 && spend.compositionCalls === 0 && (
              <p className="obs-fine">Older launches record screenshot bytes and total request size only.</p>
            )}
          </div>
        </div>
      </section>

      <section className="obs-card">
        <div className="obs-card__head">
          <div>
            <h2>By day</h2>
            <p className="obs-desc">
              Daily medians.{markers.length > 0 ? ' Vertical lines mark when a new build was first seen.' : ''}
            </p>
          </div>
        </div>
        {days.length < 2 ? (
          <p className="obs-desc" style={{ marginTop: 12 }}>Pick 7 days or All retained to see a daily trend.</p>
        ) : (
          <div className="obs-split">
            <div>
              <h3>First word</h3>
              <TrendChart
                rows={days.map(d => ({ ...d, v: d.firstWord }))}
                format={(v, axis) => v == null ? '—' : axis ? `${(v / 1_000).toFixed(v < 10_000 ? 1 : 0)} s` : seconds(v)}
                markers={markers}
                label="First word"
                onTip={setTip}
              />
            </div>
            <div>
              <h3>Cost per turn</h3>
              <TrendChart
                rows={days.map(d => ({ ...d, v: d.cost }))}
                format={v => dollars(v)}
                markers={markers}
                label="Cost per turn"
                onTip={setTip}
              />
            </div>
          </div>
        )}
      </section>
    </>
  );
}
