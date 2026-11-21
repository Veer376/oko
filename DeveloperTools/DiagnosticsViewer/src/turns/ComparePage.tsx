import { useEffect, useMemo, useState } from 'react';
import { ArrowLeftRight } from 'lucide-react';
import type { TurnList, TurnRecord, TurnSource } from '../types';
import {
  availableBuilds, compareCohorts, dollars, percent, plural, seconds,
  type MetricDelta,
} from './model';

type CompareMode = 'periods' | 'builds';
type PeriodPairId = 'today_vs_yesterday' | '7d_vs_prev7d' | '30d_vs_prev30d';

const DAY = 86_400_000;

const PERIOD_PAIRS: { id: PeriodPairId; label: string; baseLabel: string; nextLabel: string }[] = [
  { id: '7d_vs_prev7d', label: 'Last 7 days vs previous 7', baseLabel: 'Previous 7 days', nextLabel: 'Last 7 days' },
  { id: 'today_vs_yesterday', label: 'Today vs yesterday', baseLabel: 'Yesterday', nextLabel: 'Today' },
  { id: '30d_vs_prev30d', label: 'Last 30 days vs previous 30', baseLabel: 'Previous 30 days', nextLabel: 'Last 30 days' },
];

function splitByPeriodPair(turns: TurnRecord[], pair: PeriodPairId, now: number): { base: TurnRecord[]; next: TurnRecord[] } {
  const midnight = new Date(now);
  midnight.setHours(0, 0, 0, 0);
  const todayStart = midnight.getTime();

  let nextStart: number, nextEnd: number, baseStart: number, baseEnd: number;
  if (pair === 'today_vs_yesterday') {
    nextStart = todayStart;
    nextEnd = now + 60_000;
    baseStart = todayStart - DAY;
    baseEnd = todayStart;
  } else if (pair === '30d_vs_prev30d') {
    nextStart = now - 30 * DAY;
    nextEnd = now + 60_000;
    baseStart = now - 60 * DAY;
    baseEnd = nextStart;
  } else {
    nextStart = now - 7 * DAY;
    nextEnd = now + 60_000;
    baseStart = now - 14 * DAY;
    baseEnd = nextStart;
  }

  const base: TurnRecord[] = [];
  const next: TurnRecord[] = [];
  for (const t of turns) {
    if (!t.at) continue;
    const ms = Date.parse(t.at);
    if (!Number.isFinite(ms)) continue;
    if (ms >= nextStart && ms <= nextEnd) next.push(t);
    else if (ms >= baseStart && ms < baseEnd) base.push(t);
  }
  return { base, next };
}

function shortDate(ms: number): string {
  if (!ms) return '';
  return new Date(ms).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
}

function formatSignedMS(ms: number): string {
  const sign = ms > 0 ? '+' : ms < 0 ? '−' : '';
  return `${sign}${seconds(Math.abs(ms))}`;
}

function formatSignedDollars(d: number): string {
  const sign = d > 0 ? '+' : d < 0 ? '−' : '';
  return `${sign}${dollars(Math.abs(d))}`;
}

function formatSignedPP(ratioDiff: number): string {
  const pts = Math.round(ratioDiff * 100);
  const sign = pts > 0 ? '+' : pts < 0 ? '−' : '';
  return `${sign}${Math.abs(pts)} pp`;
}

function DeltaCell({ delta, format }: { delta: MetricDelta; format: 'ms' | 'dollars' | 'pp' }) {
  if (delta.diff == null) return <span className="obs-faint">—</span>;
  const primary = format === 'ms' ? formatSignedMS(delta.diff)
    : format === 'dollars' ? formatSignedDollars(delta.diff)
    : formatSignedPP(delta.diff);
  const pctText = format !== 'pp' && delta.pct != null && Number.isFinite(delta.pct)
    ? ` (${delta.pct > 0 ? '+' : delta.pct < 0 ? '−' : ''}${Math.round(Math.abs(delta.pct) * 100)}%)`
    : '';
  const cls = delta.tone === 'ok' ? 'obs-delta obs-delta--ok'
    : delta.tone === 'bad' ? 'obs-delta obs-delta--bad'
    : 'obs-delta obs-faint';
  return <span className={cls}>{primary}{pctText}</span>;
}

export function ComparePage({ data, source }: { data: TurnList; source: TurnSource }) {
  const now = Date.parse(data.generatedAt) || Date.now();
  const scoped = useMemo(() => data.turns.filter(t => t.source === source), [data.turns, source]);
  const builds = useMemo(() => availableBuilds(scoped), [scoped]);

  const [mode, setMode] = useState<CompareMode>(() => (builds.length >= 2 ? 'builds' : 'periods'));
  const [pair, setPair] = useState<PeriodPairId>('7d_vs_prev7d');
  const [baseBuild, setBaseBuild] = useState<string>(() => builds[1]?.build ?? builds[0]?.build ?? '');
  const [nextBuild, setNextBuild] = useState<string>(() => builds[0]?.build ?? '');

  // Keep selected builds valid when source switches.
  useEffect(() => {
    if (builds.length >= 2) {
      if (!builds.some(b => b.build === nextBuild)) setNextBuild(builds[0].build);
      if (!builds.some(b => b.build === baseBuild) || baseBuild === nextBuild) {
        setBaseBuild(builds[1].build);
      }
    } else if (builds.length === 1) {
      setBaseBuild(builds[0].build);
      setNextBuild(builds[0].build);
    } else {
      setBaseBuild('');
      setNextBuild('');
    }
  }, [builds, baseBuild, nextBuild]);

  const { baseTurns, nextTurns, baseLabel, nextLabel } = useMemo(() => {
    if (mode === 'builds') {
      const bMeta = builds.find(b => b.build === baseBuild);
      const nMeta = builds.find(b => b.build === nextBuild);
      return {
        baseTurns: baseBuild ? scoped.filter(t => t.build === baseBuild) : [],
        nextTurns: nextBuild ? scoped.filter(t => t.build === nextBuild) : [],
        baseLabel: bMeta ? `Build ${bMeta.label}` : 'Baseline build',
        nextLabel: nMeta ? `Build ${nMeta.label}` : 'Compare build',
      };
    }
    const meta = PERIOD_PAIRS.find(p => p.id === pair) ?? PERIOD_PAIRS[0];
    const split = splitByPeriodPair(scoped, pair, now);
    return { baseTurns: split.base, nextTurns: split.next, baseLabel: meta.baseLabel, nextLabel: meta.nextLabel };
  }, [mode, builds, baseBuild, nextBuild, scoped, pair, now]);

  const cmp = useMemo(() => compareCohorts(baseTurns, nextTurns), [baseTurns, nextTurns]);
  const maxStage = useMemo(
    () => Math.max(1, ...cmp.stages.flatMap(s => [s.base ?? 0, s.next ?? 0])),
    [cmp.stages],
  );

  const baseRate = cmp.base.turns > 0 ? cmp.base.completed / cmp.base.turns : null;
  const nextRate = cmp.next.turns > 0 ? cmp.next.completed / cmp.next.turns : null;

  return <>
    <section className="obs-card">
      <div className="obs-card__head">
        <div>
          <h2>Compare builds or periods</h2>
          <p className="obs-desc">
            Side-by-side latency, API-equivalent cost, and stage medians. Unknown values stay blank rather than zero.
          </p>
        </div>
        <div className="obs-seg" role="group" aria-label="Comparison mode">
          <button type="button" aria-pressed={mode === 'periods'} onClick={() => setMode('periods')}>Periods</button>
          <button type="button" aria-pressed={mode === 'builds'} onClick={() => setMode('builds')}>
            Builds<span className="obs-n">{builds.length}</span>
          </button>
        </div>
      </div>

      <div className="obs-compare-controls">
        {mode === 'periods' ? (
          <div className="obs-seg" role="group" aria-label="Period pair">
            {PERIOD_PAIRS.map(p => (
              <button key={p.id} type="button" aria-pressed={pair === p.id} onClick={() => setPair(p.id)}>
                {p.label}
              </button>
            ))}
          </div>
        ) : builds.length >= 2 ? (
          <div className="obs-compare-pickers">
            <label className="obs-compare-field">
              <span>Baseline</span>
              <select className="obs-select" value={baseBuild} onChange={e => setBaseBuild(e.target.value)}>
                {builds.map(b => (
                  <option key={b.build} value={b.build}>
                    {b.label} · {plural(b.n, 'turn')} ({shortDate(b.lastAt)})
                  </option>
                ))}
              </select>
            </label>
            <button
              type="button"
              className="obs-tool obs-tool--icon"
              title="Swap baseline and compare builds"
              aria-label="Swap baseline and compare builds"
              onClick={() => { setBaseBuild(nextBuild); setNextBuild(baseBuild); }}
            >
              <ArrowLeftRight size={14} aria-hidden="true" />
            </button>
            <label className="obs-compare-field">
              <span>Compare</span>
              <select className="obs-select" value={nextBuild} onChange={e => setNextBuild(e.target.value)}>
                {builds.map(b => (
                  <option key={b.build} value={b.build}>
                    {b.label} · {plural(b.n, 'turn')} ({shortDate(b.lastAt)})
                  </option>
                ))}
              </select>
            </label>
          </div>
        ) : (
          <p className="obs-fine" style={{ marginTop: 0 }}>
            {builds.length === 1
              ? `Only one build (${builds[0].label}) has turns in this source so far. Another build will appear here after your next update, or switch to Periods.`
              : 'No build IDs recorded in this source yet. Switch to Periods or another source.'}
          </p>
        )}
      </div>
    </section>

    <section className="obs-card obs-card--flush">
      <table className="obs-turns obs-compare-table">
        <thead>
          <tr>
            <th scope="col">Metric</th>
            <th scope="col" className="obs-num">
              {baseLabel}
              <span className="obs-sub">{plural(cmp.base.turns, 'turn')}</span>
            </th>
            <th scope="col" className="obs-num">
              {nextLabel}
              <span className="obs-sub">{plural(cmp.next.turns, 'turn')}</span>
            </th>
            <th scope="col" className="obs-num">Difference</th>
          </tr>
        </thead>
        <tbody>
          <tr>
            <td>Completion rate</td>
            <td className="obs-num">
              {percent(baseRate)}
              <span className="obs-sub">{cmp.base.completed}/{cmp.base.turns}</span>
            </td>
            <td className="obs-num">
              {percent(nextRate)}
              <span className="obs-sub">{cmp.next.completed}/{cmp.next.turns}</span>
            </td>
            <td className="obs-num"><DeltaCell delta={cmp.completionRate} format="pp" /></td>
          </tr>
          <tr>
            <td>First word (median)</td>
            <td className="obs-num">{seconds(cmp.base.firstWord)}</td>
            <td className="obs-num">{seconds(cmp.next.firstWord)}</td>
            <td className="obs-num"><DeltaCell delta={cmp.firstWord} format="ms" /></td>
          </tr>
          <tr>
            <td>First word (90th)</td>
            <td className="obs-num">{seconds(cmp.base.firstWord90)}</td>
            <td className="obs-num">{seconds(cmp.next.firstWord90)}</td>
            <td className="obs-num"><DeltaCell delta={cmp.firstWord90} format="ms" /></td>
          </tr>
          <tr>
            <td>Whole turn (median)</td>
            <td className="obs-num">{seconds(cmp.base.total)}</td>
            <td className="obs-num">{seconds(cmp.next.total)}</td>
            <td className="obs-num"><DeltaCell delta={cmp.total} format="ms" /></td>
          </tr>
          <tr>
            <td>Whole turn (90th)</td>
            <td className="obs-num">{seconds(cmp.base.total90)}</td>
            <td className="obs-num">{seconds(cmp.next.total90)}</td>
            <td className="obs-num"><DeltaCell delta={cmp.total90} format="ms" /></td>
          </tr>
          <tr>
            <td>Cost / turn (median)</td>
            <td className="obs-num">{dollars(cmp.base.costPerTurn)}</td>
            <td className="obs-num">{dollars(cmp.next.costPerTurn)}</td>
            <td className="obs-num"><DeltaCell delta={cmp.costPerTurn} format="dollars" /></td>
          </tr>
          <tr>
            <td>API-equivalent total</td>
            <td className="obs-num">
              {cmp.base.cost.dollars == null ? '—' : `${cmp.base.cost.partialTurns > 0 ? '≥ ' : ''}${dollars(cmp.base.cost.dollars)}`}
            </td>
            <td className="obs-num">
              {cmp.next.cost.dollars == null ? '—' : `${cmp.next.cost.partialTurns > 0 ? '≥ ' : ''}${dollars(cmp.next.cost.dollars)}`}
            </td>
            <td className="obs-num"><DeltaCell delta={cmp.totalCost} format="dollars" /></td>
          </tr>
          <tr>
            <td>Cached input share</td>
            <td className="obs-num">{percent(cmp.base.cachedShare)}</td>
            <td className="obs-num">{percent(cmp.next.cachedShare)}</td>
            <td className="obs-num"><DeltaCell delta={cmp.cachedShare} format="pp" /></td>
          </tr>
        </tbody>
      </table>
    </section>

    {cmp.stages.length > 0 && (
      <section className="obs-card">
        <h2>Where the time changed</h2>
        <p className="obs-desc">
          Median duration per stage on completed turns. Top bar is {baseLabel}; bottom bar is {nextLabel}.
        </p>
        <div className="obs-stage-cmp">
          {cmp.stages.map(row => (
            <div key={row.key} className="obs-stage-cmp__row">
              <div className="obs-stage-cmp__label">
                <span className="obs-swatch" data-g={row.group} aria-hidden="true" />
                {row.label}
              </div>
              <div className="obs-stage-cmp__bars">
                <div className="obs-stage-cmp__track">
                  <span
                    className="obs-stage-cmp__bar obs-stage-cmp__bar--base"
                    data-g={row.group}
                    style={{ width: `${row.base != null ? Math.max(2, (row.base / maxStage) * 100) : 0}%` }}
                  />
                  <span className="obs-stage-cmp__val">{seconds(row.base)}</span>
                </div>
                <div className="obs-stage-cmp__track">
                  <span
                    className="obs-stage-cmp__bar"
                    data-g={row.group}
                    style={{ width: `${row.next != null ? Math.max(2, (row.next / maxStage) * 100) : 0}%` }}
                  />
                  <span className="obs-stage-cmp__val">{seconds(row.next)}</span>
                </div>
              </div>
              <div className="obs-stage-cmp__delta">
                <DeltaCell delta={row.delta} format="ms" />
              </div>
            </div>
          ))}
        </div>
      </section>
    )}

    {cmp.byKind.length > 0 && (
      <section className="obs-card obs-card--flush">
        <div style={{ padding: '18px 20px 8px' }}>
          <h2>By turn kind</h2>
          <p className="obs-desc">Completed turns grouped by whether Oko answered directly, searched the web, or ran commands.</p>
        </div>
        <table className="obs-turns obs-compare-table">
          <thead>
            <tr>
              <th scope="col">Kind</th>
              <th scope="col" className="obs-num">First word ({baseLabel})</th>
              <th scope="col" className="obs-num">First word ({nextLabel})</th>
              <th scope="col" className="obs-num">Difference</th>
              <th scope="col" className="obs-num obs-hide-s">Whole turn Δ</th>
            </tr>
          </thead>
          <tbody>
            {cmp.byKind.map(row => (
              <tr key={row.kind}>
                <td>
                  <strong>{row.label}</strong>
                  <span className="obs-sub">{row.baseN} vs {row.nextN} completed</span>
                </td>
                <td className="obs-num">{seconds(row.firstWord.base)}</td>
                <td className="obs-num">{seconds(row.firstWord.next)}</td>
                <td className="obs-num"><DeltaCell delta={row.firstWord} format="ms" /></td>
                <td className="obs-num obs-hide-s"><DeltaCell delta={row.total} format="ms" /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>
    )}
  </>;
}
