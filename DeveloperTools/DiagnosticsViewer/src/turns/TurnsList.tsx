import { useEffect, useMemo, useRef, useState } from 'react';
import {
  Check, CircleAlert, Clock3, HelpCircle, Image as ImageIcon, Lock, Radio, Search, Square, X,
} from 'lucide-react';
import type { TurnList, TurnOutcome, TurnRecord, TurnSource } from '../types';
import {
  PRICING, chips, count, dollars, median, percent, plural, searches, seconds, shape, totalCost, turnCost, usualTimes, when,
  type Chip, type Tone,
} from './model';

export type PeriodId = 'today' | '7d' | '30d' | 'build' | 'all';
type FilterId = 'all' | 'slow' | 'expensive' | 'problems' | 'commands' | 'search' | 'evidence';
type SortKey = 'at' | 'firstWord' | 'total' | 'calls' | 'tokens' | 'cost';

const DAY = 86_400_000;

export function OutcomeBadge({ outcome, stopped }: { outcome: TurnOutcome; stopped?: boolean }) {
  if (outcome === 'completed') {
    return <span className="obs-status obs-status--ok"><Check size={13} aria-hidden="true" />Completed</span>;
  }
  if (outcome === 'failed') {
    return <span className="obs-status obs-status--bad"><X size={13} aria-hidden="true" />Failed</span>;
  }
  if (outcome === 'cancelled') {
    return <span className="obs-status"><Square size={12} aria-hidden="true" />{stopped ? 'Stopped' : 'Cancelled'}</span>;
  }
  if (outcome === 'running') {
    return <span className="obs-status obs-status--warn"><Radio size={13} aria-hidden="true" />Running</span>;
  }
  return <span className="obs-status"><HelpCircle size={13} aria-hidden="true" />No end recorded</span>;
}

export function WhyChip({ chip }: { chip: Chip }) {
  const icon = (tone: Tone) => {
    if (tone === 'bad') return <X size={11} aria-hidden="true" />;
    if (tone === 'evidence') return <HelpCircle size={11} aria-hidden="true" />;
    if (tone === 'wait') return <Lock size={11} aria-hidden="true" />;
    if (tone === 'slow') return <Clock3 size={11} aria-hidden="true" />;
    if (tone === 'cost') return <ImageIcon size={11} aria-hidden="true" />;
    return null;
  };
  return <span className={`obs-chip obs-chip--${chip.tone}`}>{icon(chip.tone)}{chip.text}</span>;
}

export function inPeriod(at: string | null, period: PeriodId, now: number, buildSinceMS?: number | null): boolean {
  if (period === 'all') return true;
  if (!at) return false;
  const ms = Date.parse(at);
  if (!Number.isFinite(ms)) return false;
  if (period === 'today') {
    const midnight = new Date(now);
    midnight.setHours(0, 0, 0, 0);
    return ms >= midnight.getTime();
  }
  if (period === 'build') {
    return buildSinceMS != null ? ms >= buildSinceMS : true;
  }
  if (period === '30d') return ms >= now - 30 * DAY;
  return ms >= now - 7 * DAY;
}

const FILTERS: { id: FilterId; label: string; match: (t: TurnRecord, c: Chip[], costCut: number | null) => boolean }[] = [
  { id: 'all', label: 'All', match: () => true },
  { id: 'slow', label: 'Slow', match: (_, c) => c.some(x => x.tone === 'slow') },
  { id: 'expensive', label: 'Expensive', match: (t, _, cut) => { const d = turnCost(t).dollars; return cut != null && d != null && d >= cut; } },
  { id: 'problems', label: 'Stopped or failed', match: t => t.outcome !== 'completed' },
  { id: 'commands', label: 'Commands', match: t => t.commands.length > 0 },
  { id: 'search', label: 'Web search', match: t => searches(t) > 0 },
  { id: 'evidence', label: 'Missing evidence', match: t => t.evidence.missing.length > 0 },
];

const SORT_VALUE: Record<SortKey, (t: TurnRecord) => number | null> = {
  at: t => (t.at ? Date.parse(t.at) : null),
  firstWord: t => t.firstWordMS,
  total: t => t.totalMS,
  calls: t => t.calls.length,
  tokens: t => t.tokens?.input ?? null,
  cost: t => turnCost(t).dollars,
};

export function TurnsList({
  data, questions, hideText, period, source, buildSinceMS, onOpen, onOrderedIds,
}: {
  data: TurnList;
  questions: Record<string, string>;
  hideText: boolean;
  period: PeriodId;
  source: TurnSource;
  buildSinceMS?: number | null;
  onOpen: (id: string) => void;
  onOrderedIds?: (ids: string[]) => void;
}) {
  const [filter, setFilter] = useState<FilterId>('all');
  const [query, setQuery] = useState('');
  const [sort, setSort] = useState<{ key: SortKey; dir: -1 | 1 }>({ key: 'at', dir: -1 });
  const searchRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        searchRef.current?.focus();
      }
      if (e.key === 'Escape' && document.activeElement === searchRef.current) {
        setQuery('');
        searchRef.current?.blur();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  const now = Date.parse(data.generatedAt) || Date.now();

  // Compute usual times from all retained turns of the same source for stable baselines.
  const usual = useMemo(
    () => usualTimes(data.turns.filter(t => t.source === source)),
    [data.turns, source],
  );

  const scoped = useMemo(
    () => data.turns.filter(t => t.source === source && inPeriod(t.at, period, now, buildSinceMS)),
    [data.turns, source, period, now, buildSinceMS],
  );

  const withChips = useMemo(
    () => scoped.map(t => ({ turn: t, chips: chips(t, usual), cost: turnCost(t) })),
    [scoped, usual],
  );

  const costCut = useMemo(() => {
    const med = median(withChips.map(x => x.cost.dollars));
    return med != null && med > 0 ? 2 * med : null;
  }, [withChips]);

  const periodCost = useMemo(() => totalCost(scoped), [scoped]);
  const medianCost = useMemo(() => median(withChips.map(x => x.cost.dollars)), [withChips]);

  const counts = useMemo(() => {
    const out: Record<FilterId, number> = { all: 0, slow: 0, expensive: 0, problems: 0, commands: 0, search: 0, evidence: 0 };
    for (const f of FILTERS) out[f.id] = withChips.filter(x => f.match(x.turn, x.chips, costCut)).length;
    return out;
  }, [withChips, costCut]);

  const rows = useMemo(() => {
    const active = FILTERS.find(f => f.id === filter) ?? FILTERS[0];
    const q = query.trim().toLowerCase();
    const filtered = withChips.filter(({ turn, chips: c }) => {
      if (!active.match(turn, c, costCut)) return false;
      if (!q) return true;
      const text = hideText ? '' : (questions[turn.id] ?? '');
      return text.toLowerCase().includes(q) || turn.id.toLowerCase().includes(q) || shape(turn).toLowerCase().includes(q);
    });
    const getter = SORT_VALUE[sort.key];
    return [...filtered].sort((a, b) => {
      const av = getter(a.turn) ?? -Infinity;
      const bv = getter(b.turn) ?? -Infinity;
      return (av - bv) * sort.dir;
    });
  }, [withChips, filter, query, hideText, questions, sort]);

  useEffect(() => {
    onOrderedIds?.(rows.map(r => r.turn.id));
  }, [rows, onOrderedIds]);

  const unsentCount = useMemo(
    () => data.unsent.filter(u => u.source === source && inPeriod(u.at, period, now, buildSinceMS)).length,
    [data.unsent, source, period, now, buildSinceMS],
  );

  const toggleSort = (key: SortKey) => {
    setSort(prev => prev.key === key ? { key, dir: prev.dir === -1 ? 1 : -1 } : { key, dir: -1 });
  };

  const renderTh = (key: SortKey | null, label: string, cls = '') => {
    const on = key !== null && sort.key === key;
    return <th className={cls} scope="col" aria-sort={on ? (sort.dir < 0 ? 'descending' : 'ascending') : undefined}>
      {key ? <button type="button" className={`obs-sort${on ? ' is-on' : ''}`} onClick={() => toggleSort(key)}>
        {label}<span className="obs-sort__arrow" aria-hidden="true">{on ? (sort.dir < 0 ? '↓' : '↑') : ''}</span>
      </button> : label}
    </th>;
  };

  const questionText = (t: TurnRecord): string | null => hideText ? null : (questions[t.id] ?? null);

  return <>
    <div className="obs-toolbar">
      <div className="obs-search-wrap">
        <Search size={14} className="obs-search-icon" aria-hidden="true" />
        <input
          ref={searchRef}
          className="obs-search"
          type="search"
          value={query}
          onChange={e => setQuery(e.target.value)}
          placeholder={hideText ? 'Search by turn ID or kind (text hidden)' : 'Search questions from the last 24 hours'}
          aria-label="Search turns"
        />
      </div>
      <div className="obs-filter-chips" role="group" aria-label="Filter turns">
        {FILTERS.map(f => <button
          key={f.id}
          type="button"
          className="obs-fchip"
          aria-pressed={filter === f.id}
          onClick={() => setFilter(f.id)}
        >
          {f.label}<span className="obs-n">{counts[f.id]}</span>
        </button>)}
      </div>
    </div>

    {!scoped.length ? (
      <div className="obs-card obs-empty">
        <h2>No turns in this period</h2>
        <p>Use Oko, or pick a longer period or another source. The turn ledger keeps up to 90 days.</p>
      </div>
    ) : !rows.length ? (
      <div className="obs-card obs-empty">
        <h2>No turns match</h2>
        <p>Clear the search or pick another filter.</p>
        <button type="button" onClick={() => { setFilter('all'); setQuery(''); }}>Clear filters</button>
      </div>
    ) : (
      <div className="obs-card obs-card--flush">
        <table className="obs-turns">
          <thead>
            <tr>
              {renderTh('at', 'Turn')}
              {renderTh('firstWord', 'First word', 'obs-num')}
              {renderTh('total', 'Whole turn', 'obs-num')}
              {renderTh('calls', 'Steps', 'obs-num obs-hide-s')}
              {renderTh('tokens', 'Input', 'obs-num obs-hide-s')}
              {renderTh('cost', 'Cost', 'obs-num')}
              {renderTh(null, 'Outcome', 'obs-hide-xs')}
            </tr>
          </thead>
          <tbody>
            {rows.map(({ turn: t, chips: c, cost }) => {
              const q = questionText(t);
              const nSearch = searches(t);
              const subStep = [
                t.commands.length ? `${t.commands.length} cmd` : null,
                nSearch ? plural(nSearch, 'search', 'searches') : null,
              ].filter(Boolean).join(' · ');
              const cachedShare = t.tokens?.input && t.tokens.cached != null
                ? `${percent(t.tokens.cached / t.tokens.input)} cached`
                : t.tokens?.input != null ? '—' : 'unknown';
              return <tr key={t.id} onClick={e => {
                if (!(e.target as HTMLElement).closest('a')) onOpen(t.id);
              }}>
                <td className="obs-turn-cell">
                  <a
                    href={`#/turn/${t.id}`}
                    className={q ? 'obs-q' : 'obs-q obs-faint'}
                    onClick={e => { e.preventDefault(); onOpen(t.id); }}
                  >
                    {q ?? (hideText ? 'Text hidden' : 'Text expired')}
                  </a>
                  <span className="obs-meta">{shape(t)} · {when(t.at, now)}</span>
                  {c.length > 0 && <span className="obs-chips">
                    {c.slice(0, 2).map((ch, idx) => <WhyChip key={idx} chip={ch} />)}
                    {c.length > 2 && <span className="obs-chip obs-chip--more">+{c.length - 2}</span>}
                  </span>}
                </td>
                <td className="obs-num">{seconds(t.firstWordMS)}</td>
                <td className="obs-num">{seconds(t.totalMS)}</td>
                <td className="obs-num obs-hide-s">
                  {plural(t.calls.length, 'call')}
                  {subStep && <span className="obs-sub">{subStep}</span>}
                </td>
                <td className="obs-num obs-hide-s">
                  {t.tokens?.input != null ? count(t.tokens.input) : '—'}
                  <span className="obs-sub">{cachedShare}</span>
                </td>
                <td className="obs-num" title={cost.dollars == null ? 'Model or token pricing unavailable' : 'API-equivalent cost'}>
                  {cost.dollars == null ? '—' : `${cost.partial ? '≥ ' : ''}${dollars(cost.dollars)}`}
                </td>
                <td className="obs-hide-xs">
                  <OutcomeBadge outcome={t.outcome} stopped={t.stopped} />
                  {t.evidence.missing.length > 0 && (
                    <span className="obs-sub" title="Missing expected diagnostic events">
                      <CircleAlert size={11} style={{ verticalAlign: '-1px', marginRight: 3 }} aria-hidden="true" />
                      {plural(t.evidence.missing.length, 'gap')}
                    </span>
                  )}
                </td>
              </tr>;
            })}
          </tbody>
        </table>
      </div>
    )}

    {scoped.length > 0 && (
      <p className="obs-footnote">
        API-equivalent total:{' '}
        {periodCost.dollars == null ? 'unknown'
          : `${periodCost.partialTurns > 0 ? '≥ ' : ''}${dollars(periodCost.dollars)}`}
        {medianCost != null ? ` · median ${dollars(medianCost)} / turn` : ''}
        {periodCost.unknownTurns > 0 ? ` · ${plural(periodCost.unknownTurns, 'turn')} unpriced` : ''}
        {' '}· rates checked {PRICING.checkedAt}.
      </p>
    )}
    {unsentCount > 0 && (
      <p className="obs-footnote">
        {plural(unsentCount, 'interaction')} in this period did not reach the agent (no speech, too short, or reset).
      </p>
    )}
  </>;
}
