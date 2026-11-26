import { useEffect, useMemo, useState } from 'react';
import {
  Camera, Check, ChevronLeft, ChevronRight, Copy, HelpCircle,
  Keyboard, Lock, MessageSquare, Mic, Search, Terminal, Volume2, X,
} from 'lucide-react';
import type {
  GapCause, TurnDetail, TurnList, TurnRecord, TurnTextResult,
} from '../types';
import {
  COMPARED_GROUP, COMPARED_LABEL, GROUPS, PRICING, STAGES, bytes, callCost, callTimes, chips, count,
  dollars, friendly, isSlow, percent, plural, priceFor, searches, seconds, segments, shape, shapeOf, socketTimingLines,
  turnCost, turnEnd, usualTimes, when, type Compared, type Segment,
} from './model';
import { SegmentedBar, Timeline } from './Timeline';
import { OutcomeBadge, WhyChip } from './TurnsList';

const CAUSES: Record<GapCause, string> = {
  notRecorded: 'Never recorded on this code path.',
  dropped: 'Dropped while writing (the writer lost records in this launch).',
  retention: 'Removed by retention (an earlier segment of this launch rotated out).',
  quit: 'Oko quit mid-turn (the launch stopped writing without finishing).',
};

function explainSegment(t: TurnRecord, seg: Segment): string {
  switch (seg.stage) {
    case 'you': return 'You were holding the key and speaking. This is your time and never counts as slowness.';
    case 'transcribe': return 'Speech transcription was finishing after you released the key.';
    case 'capture': return 'Oko captured the active screen or window.';
    case 'prepare': {
      const bits = [
        t.prep?.imageEncodeMS != null ? `encoded screenshots in ${seconds(t.prep.imageEncodeMS)}${t.prep.encodedImageBytes != null ? ` (${bytes(t.prep.encodedImageBytes)})` : ''}` : null,
        t.prep?.requestBuildMS != null ? `built request in ${seconds(t.prep.requestBuildMS)}` : null,
      ].filter(Boolean).join('; ');
      return bits ? `Oko assembled the request (${bits}).` : 'Oko assembled the request: instructions, conversation history, images and your question.';
    }
    case 'connect': return 'Oko was opening a connection to OpenAI. A reused connection takes almost nothing.';
    case 'upload': {
      const c = t.calls.find(x => x.index === seg.call);
      const size = c?.requestBytes != null ? ` ${bytes(c.requestBytes)}` : '';
      const imgs = c?.images ? ` with ${plural(c.images, 'image')}` : '';
      return `Oko handed the request${size}${imgs} to the transport. Bytes may still be in transit when the local send returns.`;
    }
    case 'accept': return 'From local send completion to response.created. This can include network delivery and provider processing.';
    case 'send': {
      const c = t.calls.find(x => x.index === seg.call);
      const size = c?.requestBytes != null ? ` ${bytes(c.requestBytes)}` : '';
      const imgs = c?.images ? ` with ${plural(c.images, 'image')}` : '';
      return `Oko sent the request${size}${imgs} and waited for OpenAI to accept it (response.created).`;
    }
    case 'think': return 'The model was reading the request and thinking before the first word arrived.';
    case 'thinkTool': return 'The model was reading the request, thinking, and deciding to call a command.';
    case 'search': return 'OpenAI ran a web search inside this model call.';
    case 'write': return 'The model was streaming the answer. The first word appeared when this began.';
    case 'finish': return 'The last text had arrived; Oko waited for OpenAI to close the response stream.';
    case 'codex': return 'Codex handled this turn. Per-call detail is recorded for the harness runtime.';
    case 'noResponse': return 'This call ended without an observed response.created event.';
    case 'open': return 'This call started, but no end event was recorded.';
    case 'consent': return 'Oko was waiting for you to allow the command. This is your time, not Oko’s.';
    case 'run': {
      const cmd = seg.command != null ? t.commands[seg.command] : null;
      const exit = cmd?.exitCode != null ? ` (exit ${cmd.exitCode})` : '';
      const out = cmd?.outputBytes != null ? ` · ${bytes(cmd.outputBytes)}${cmd.outputTruncated ? ' (truncated)' : ''}` : '';
      return `The command ran on your Mac${exit}${out}.`;
    }
    case 'action': {
      const a = seg.action;
      if (!a) return 'Oko acted on the Mac.';
      const verb = a.kind === 'open' ? 'opened' : a.kind === 'insertHere' ? 'inserted text into' : 'copied to the clipboard for';
      return `Oko ${verb} ${a.app ?? 'the active app'}.`;
    }
    case 'speechPrep': return 'Oko was preparing spoken audio while the answer was still being written.';
    case 'speech': return 'Oko was speaking the answer aloud.';
    case 'gap': return 'No event explains this gap between steps. If it recurs, that code path needs an event.';
  }
}

function callReturnedLabel(c: TurnRecord['calls'][number]): string {
  if (c.finishedMS == null) return 'No end recorded';
  if (c.createdMS == null) return 'Response start unavailable';
  if ((c.functionCalls ?? 0) > 0) return plural(c.functionCalls!, 'command requested', 'commands requested');
  if ((c.webSearches ?? 0) > 0) return 'Searched the web, then answered';
  return 'Answered';
}

const actionLabel = (kind: TurnRecord['actions'][number]['kind'], app: string | null) => {
  if (kind === 'open') return app ? `Opened ${app}` : 'Opened item';
  if (kind === 'insertHere') return app ? `Inserted text into ${app}` : 'Inserted text';
  return 'Copied to clipboard';
};

export function TurnPage({
  id, list, orderedIds, hideText, fetchJson, onBack, onOpen,
}: {
  id: string;
  list: TurnList;
  orderedIds: string[];
  hideText: boolean;
  fetchJson: <T>(path: string, signal?: AbortSignal) => Promise<T>;
  onBack: () => void;
  onOpen: (id: string) => void;
}) {
  const [detail, setDetail] = useState<TurnDetail | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [text, setText] = useState<TurnTextResult | null>(null);
  const [fromMode, setFromMode] = useState<'start' | 'release'>('start');
  const [selectedSeg, setSelectedSeg] = useState<Segment | null>(null);
  const [showAnswer, setShowAnswer] = useState(false);
  const [copiedId, setCopiedId] = useState<'idle' | 'done' | 'failed'>('idle');
  const [copiedRaw, setCopiedRaw] = useState<'idle' | 'done'>('idle');

  useEffect(() => {
    const controller = new AbortController();
    setLoading(true);
    setError(null);
    setSelectedSeg(null);
    setShowAnswer(false);
    setFromMode('start');
    void fetchJson<TurnDetail>(`/api/turns/${encodeURIComponent(id)}`, controller.signal)
      .then(data => { if (!controller.signal.aborted) { setDetail(data); setLoading(false); } })
      .catch(err => {
        if (!controller.signal.aborted) {
          setError(err instanceof Error ? err.message : 'Unable to load turn');
          setDetail(null);
          setLoading(false);
        }
      });
    return () => controller.abort();
  }, [id, fetchJson]);

  // While this turn is running, silently refresh its detail whenever the turn list polls.
  const listSummary = useMemo(() => list.turns.find(t => t.id === id) ?? null, [list.turns, id]);
  const isLive = detail?.outcome === 'running' || listSummary?.outcome === 'running';
  useEffect(() => {
    if (!isLive) return;
    const controller = new AbortController();
    void fetchJson<TurnDetail>(`/api/turns/${encodeURIComponent(id)}`, controller.signal)
      .then(data => { if (!controller.signal.aborted) setDetail(data); })
      .catch(() => { /* keep last known state on transient poll error */ });
    return () => controller.abort();
  }, [id, isLive, list.generatedAt, fetchJson]);

  // Never fetch captured text when Hide text is active.
  useEffect(() => {
    if (hideText) { setText(null); return; }
    const controller = new AbortController();
    void fetchJson<TurnTextResult>(`/api/turns/${encodeURIComponent(id)}/text`, controller.signal)
      .then(data => { if (!controller.signal.aborted) setText(data); })
      .catch(() => { if (!controller.signal.aborted) setText(null); });
    return () => controller.abort();
  }, [id, hideText, isLive ? list.generatedAt : null, fetchJson]);

  const usual = useMemo(
    () => detail ? usualTimes(list.turns.filter(t => t.source === detail.source)) : { turns: {}, calls: {} },
    [list.turns, detail?.source],
  );

  const segs = useMemo(() => detail ? segments(detail) : [], [detail]);

  const idx = orderedIds.indexOf(id);
  const newerId = idx > 0 ? orderedIds[idx - 1] : null;
  const olderId = idx >= 0 && idx < orderedIds.length - 1 ? orderedIds[idx + 1] : null;

  const nav = <div className="obs-crumbs">
    <a href="#/turns" className="obs-back" onClick={e => { e.preventDefault(); onBack(); }}>
      <ChevronLeft size={15} aria-hidden="true" />Turns
    </a>
    <div className="obs-crumbs__step">
      <a
        href={newerId ? `#/turn/${newerId}` : undefined}
        className={`obs-step-btn${newerId ? '' : ' is-off'}`}
        aria-label="Newer turn"
        title="Newer turn"
        onClick={e => { e.preventDefault(); if (newerId) onOpen(newerId); }}
      >
        <ChevronLeft size={16} aria-hidden="true" />
      </a>
      <a
        href={olderId ? `#/turn/${olderId}` : undefined}
        className={`obs-step-btn${olderId ? '' : ' is-off'}`}
        aria-label="Older turn"
        title="Older turn"
        onClick={e => { e.preventDefault(); if (olderId) onOpen(olderId); }}
      >
        <ChevronRight size={16} aria-hidden="true" />
      </a>
    </div>
  </div>;

  if (loading) {
    return <>{nav}<div className="obs-card obs-empty"><p>Loading turn…</p></div></>;
  }
  if (error || !detail) {
    return <>
      {nav}
      <div className="obs-card obs-empty">
        <h2>Turn not found</h2>
        <p>{error || 'It may have been removed by retention. The journal keeps up to seven days.'}</p>
      </div>
    </>;
  }

  const t = detail;
  const now = Date.parse(list.generatedAt) || Date.now();
  const base = usual.turns[shapeOf(t)];
  const turnChips = chips(t, usual);
  const cost = turnCost(t);
  const modelPrice = priceFor(t.model);
  const costSub = cost.dollars == null
    ? (!t.model || t.model === 'openai-native' ? 'Model not recorded'
      : !modelPrice ? `No price for ${t.model}` : 'No tokens reported')
    : cost.partial ? 'A call reported no tokens'
    : `At ${t.model} API rates (${modelPrice?.checkedAt ?? PRICING.checkedAt})`;
  const from = fromMode === 'release' && t.voice?.keyUpMS != null ? t.voice.keyUpMS : 0;
  const to = t.outcome === 'running' ? turnEnd(t) : Math.max(t.totalMS ?? 0, turnEnd(t));

  const usualOf = (sg: Segment): number | null => {
    const compared = STAGES[sg.stage].compared;
    if (!compared) return null;
    if (sg.call != null) return usual.calls[`${shapeOf(t)}#${sg.call}`]?.[compared] ?? null;
    return base?.[compared] ?? null;
  };

  const activeDetail = selectedSeg && segs.find(
    s => s.lane === selectedSeg.lane && s.stage === selectedSeg.stage && s.start === selectedSeg.start,
  ) || null;

  const presentGroups = new Set(segs.filter(s => s.end > from).map(s => STAGES[s.stage].group));
  const legendGroups = GROUPS.filter(g => presentGroups.has(g.id));
  const marks = t.firstWordMS != null && t.firstWordMS >= from
    ? [{ at: t.firstWordMS, label: `First word ${seconds(t.firstWordMS - from)}` }]
    : [];

  const question = hideText ? null : (text?.question ?? null);
  const answer = hideText ? null : (text?.answer ?? null);
  const nSearches = searches(t);
  const stepSub = [
    t.commands.length ? plural(t.commands.length, 'command') : null,
    nSearches ? plural(nSearches, 'web search', 'web searches') : null,
  ].filter(Boolean).join(' · ') || 'No tools';

  const metaParts = [
    shape(t),
    when(t.at, now),
    t.model ? `${t.model}${t.effort ? `, ${t.effort}` : ''}` : null,
    t.build ? `build ${t.build.slice(0, 8)}` : null,
  ].filter(Boolean).join(' · ');

  const copyTurnId = async () => {
    try {
      await navigator.clipboard.writeText(t.id);
      setCopiedId('done');
    } catch {
      setCopiedId('failed');
    }
    window.setTimeout(() => setCopiedId('idle'), 1500);
  };

  const rawText = t.events.map(e =>
    `${e.sequence != null ? `#${e.sequence} ` : ''}${e.atMS != null ? `${Math.round(e.atMS)}ms ` : ''}${e.event}${e.outcome ? ` (${e.outcome})` : ''}`,
  ).join('\n');

  const copyRawEvents = async () => {
    try {
      await navigator.clipboard.writeText(JSON.stringify(t.events, null, 2));
      setCopiedRaw('done');
      window.setTimeout(() => setCopiedRaw('idle'), 1500);
    } catch { /* clipboard unavailable */ }
  };

  const missingMap = new Map(t.evidence.missing.map(m => [m.event, m.cause]));
  const recordedExpected = t.evidence.expected.filter(e => !missingMap.has(e));
  const droppedCount = list.writer.health.droppedRecords ?? list.writer.health.dropped ?? null;

  return <>
    {nav}

    <div className="obs-turn-head">
      <p className="obs-turn-head__meta">
        <span>{metaParts}</span>
        <button
          type="button"
          className={`obs-copy${copiedId === 'done' ? ' is-done' : copiedId === 'failed' ? ' is-failed' : ''}`}
          aria-label="Copy turn ID"
          onClick={() => void copyTurnId()}
        >
          {copiedId === 'done' ? <Check size={12} aria-hidden="true" /> : <Copy size={12} aria-hidden="true" />}
          {copiedId === 'done' ? 'Copied' : t.id}
        </button>
      </p>
      <h1 className={question ? '' : 'obs-faint'}>
        {question ?? (hideText ? 'Text hidden' : 'Text expired after 24 hours')}
      </h1>
      {answer && <>
        <p className={`obs-answer${showAnswer ? ' is-open' : ''}`}>
          {answer}{text?.answerTruncated ? ' [truncated]' : ''}
        </p>
        {answer.length > 140 && (
          <button type="button" className="obs-link" onClick={() => setShowAnswer(v => !v)}>
            {showAnswer ? 'Show less' : 'Show the whole answer'}
          </button>
        )}
      </>}
      <div className="obs-turn-head__status">
        <OutcomeBadge outcome={t.outcome} stopped={t.stopped} />
        {t.failure && <span className="obs-faint">{friendly(t.failure)}</span>}
        {t.outcome === 'cancelled' && t.lastStage && <span className="obs-faint">Last stage: {t.lastStage}</span>}
        {t.source === 'test' && <span className="obs-faint">Test launch ({t.sourceReason})</span>}
      </div>
    </div>

    <div className="obs-tiles">
      <div className="obs-tile">
        <span className="obs-tile__label">First word</span>
        <strong className="obs-tile__value">{seconds(t.firstWordMS)}</strong>
        {base?.firstWord != null && <span className="obs-tile__sub">Usual {seconds(base.firstWord)}</span>}
      </div>
      <div className="obs-tile">
        <span className="obs-tile__label">Whole turn</span>
        <strong className="obs-tile__value">{t.totalMS == null ? 'Unknown' : seconds(t.totalMS)}</strong>
        <span className="obs-tile__sub">
          {t.voice?.keyUpMS != null ? `You spoke for ${seconds(t.voice.keyUpMS)}` : t.input === 'voice' ? 'Voice' : 'Typed'}
        </span>
      </div>
      <div className="obs-tile">
        <span className="obs-tile__label">Steps</span>
        <strong className="obs-tile__value">{plural(t.calls.length, 'call')}</strong>
        <span className="obs-tile__sub">{stepSub}</span>
      </div>
      <div className="obs-tile">
        <span className="obs-tile__label">Input tokens</span>
        <strong className="obs-tile__value">{t.tokens?.input != null ? count(t.tokens.input) : 'Unknown'}</strong>
        {t.tokens?.input != null && (
          <span className="obs-tile__sub">
            {t.tokens.cached != null ? `${percent(t.tokens.cached / t.tokens.input)} from cache` : 'Cache unknown'}
            {t.tokens.output != null ? ` · ${count(t.tokens.output)} out` : ''}
          </span>
        )}
      </div>
      <div className="obs-tile">
        <span className="obs-tile__label">API-equivalent cost</span>
        <strong className="obs-tile__value">
          {cost.dollars == null ? 'Unknown' : `${cost.partial ? '≥ ' : ''}${dollars(cost.dollars)}`}
        </strong>
        <span className="obs-tile__sub">{costSub}</span>
      </div>
    </div>

    {turnChips.length > 0 && (
      <div className="obs-chips obs-chips--lead">
        {turnChips.map((ch, i) => <WhyChip key={i} chip={ch} />)}
      </div>
    )}

    {/* Timeline */}
    <section className="obs-card">
      <div className="obs-card__head">
        <div>
          <h2>Timeline</h2>
          <p className="obs-desc">
            {t.voice ? 'From the moment you pressed the key. Lighter parts overlap other work.'
              : 'From the moment you sent it. Lighter parts overlap other work.'}
          </p>
        </div>
        {t.voice?.keyUpMS != null && (
          <div className="obs-seg" role="group" aria-label="Timeline start">
            <button type="button" aria-pressed={fromMode === 'start'} onClick={() => setFromMode('start')}>Key down</button>
            <button type="button" aria-pressed={fromMode === 'release'} onClick={() => setFromMode('release')}>Key release</button>
          </div>
        )}
      </div>

      {segs.length > 0 ? <>
        <ul className="obs-legend">
          {legendGroups.map(g => <li key={g.id}><span className="obs-swatch" data-g={g.id} />{g.label}</li>)}
        </ul>
        <Timeline
          segs={segs}
          from={from}
          to={to}
          marks={marks}
          selected={activeDetail}
          onSelect={seg => setSelectedSeg(seg)}
          usualOf={usualOf}
        />
        {activeDetail ? (() => {
          const st = STAGES[activeDetail.stage];
          const dur = activeDetail.end - activeDetail.start;
          const u = usualOf(activeDetail);
          return <div className="obs-seg-detail" aria-live="polite">
            <div className="obs-seg-detail__head">
              <span className="obs-swatch" data-g={st.group} />
              <strong>{activeDetail.lane} · {st.label}</strong>
              <button type="button" className="obs-icon-btn" aria-label="Close details" onClick={() => setSelectedSeg(null)}>
                <X size={15} aria-hidden="true" />
              </button>
            </div>
            <dl className="obs-facts">
              <div><dt>Took</dt><dd>{seconds(dur)}</dd></div>
              <div><dt>From</dt><dd>{seconds(activeDetail.start - from)} → {seconds(activeDetail.end - from)}</dd></div>
              {u != null && <div>
                <dt>Usual</dt>
                <dd>
                  {seconds(u)}
                  {isSlow(dur, u) && <span className="obs-delta obs-delta--bad">{(dur / u).toFixed(1)}×</span>}
                </dd>
              </div>}
            </dl>
            <p>{explainSegment(t, activeDetail)}</p>
          </div>;
        })() : <p className="obs-hint">Select any part for what happened and how it compares.</p>}
      </> : <p className="obs-hint">No timed segments were recorded for this turn.</p>}
    </section>

    {/* Model calls */}
    {t.calls.length > 0 && (
      <section className="obs-card">
        <div className="obs-card__head">
          <div>
            <h2>Model calls</h2>
            <p className="obs-desc">One card per request to OpenAI: what it carried, its tokens and how each part compared with usual.</p>
          </div>
        </div>
        <div className="obs-calls">
          {t.calls.map(c => {
            const cSegs = segs.filter(s => s.call === c.index && s.stage !== 'gap');
            const mine = callTimes(t, c.index);
            const cBase = usual.calls[`${shapeOf(t)}#${c.index}`];
            const comparedKeys: Compared[] = (['send', 'think', 'write'] as Compared[]).filter(k => mine[k] != null);
            const tk = c.tokens;
            const cCost = callCost(c, t.model);
            const freshInput = tk?.input != null
              ? Math.max(0, tk.input - (tk.cached ?? 0) - (tk.cacheWrite ?? 0))
              : null;
            const requestParts = (c.composition ? [
              c.composition.screenshotBytes > 0 ? { label: 'Screenshots', value: c.composition.screenshotBytes } : null,
              c.composition.instructionsBytes > 0 ? { label: 'Instructions', value: c.composition.instructionsBytes } : null,
              c.composition.historyTextBytes > 0 ? { label: 'History text', value: c.composition.historyTextBytes } : null,
              c.composition.commandOutputBytes > 0 ? { label: 'Command output', value: c.composition.commandOutputBytes } : null,
            ] : [
              c.imageBytes != null && c.imageBytes > 0 ? { label: 'Screenshots', value: c.imageBytes } : null,
              c.requestBytes != null && c.imageBytes != null && c.requestBytes > c.imageBytes
                ? { label: 'Other request', value: c.requestBytes - c.imageBytes } : null,
            ]).filter((x): x is { label: string; value: number } => x !== null);
            const maxPart = Math.max(...requestParts.map(x => x.value), 1);

            const planUsageBits = c.planUsage ? [
              c.planUsage.primaryUsedPercent != null ? `plan ${Math.round(c.planUsage.primaryUsedPercent)}% primary` : null,
              c.planUsage.secondaryUsedPercent != null ? `${Math.round(c.planUsage.secondaryUsedPercent)}% secondary` : null,
            ].filter(Boolean).join(' / ') : null;

            const transportBits = [
              c.images != null ? plural(c.images, 'image') : null,
              c.transport ? `${c.transport === 'socket' ? 'socket' : 'HTTP'}${c.reused != null ? (c.reused ? ', reused' : ', new connection') : ''}` : null,
              c.waitMS != null && c.waitMS > 0 ? `waited ${seconds(c.waitMS)}` : null,
              c.retries ? plural(c.retries, 'retry', 'retries') : null,
              c.fallback ? `fallback: ${c.fallback}` : null,
              planUsageBits,
            ].filter(Boolean).join(' · ');

            return <article className="obs-call" key={c.index}>
              <header className="obs-call__head">
                <h3>Model call {c.index}</h3>
                <span className="obs-faint">{callReturnedLabel(c)}</span>
                <span className="obs-call__time">{c.finishedMS == null ? '—' : seconds(c.finishedMS)}</span>
              </header>
              <SegmentedBar
                title={`Model call ${c.index}`}
                parts={cSegs.map(s => ({ value: s.end - s.start, label: STAGES[s.stage].label, group: STAGES[s.stage].group }))}
              />
              <div className="obs-call__grid">
                <div>
                  <h4>{c.requestBytes != null ? `Sent ${bytes(c.requestBytes)}` : 'Request'}</h4>
                  {requestParts.length > 0 ? (
                    <ul className="obs-blist">
                      {requestParts.map(p => <li key={p.label}>
                        <span className="obs-blist__label">{p.label}</span>
                        <span className="obs-blist__track">
                          <span className="obs-blist__bar" style={{ width: `${Math.max(2, (p.value / maxPart) * 100)}%` }} />
                          <span className="obs-blist__v">{bytes(p.value)}</span>
                        </span>
                      </li>)}
                    </ul>
                  ) : c.inputItems != null || c.toolResults != null ? (
                    <table className="obs-mini"><tbody>
                      {c.inputItems != null && <tr><th scope="row">Input items</th><td className="obs-num">{c.inputItems}</td></tr>}
                      {c.toolResults != null && <tr><th scope="row">Tool results</th><td className="obs-num">{c.toolResults}</td></tr>}
                    </tbody></table>
                  ) : <p className="obs-fine">Request size not reported.</p>}
                  {transportBits && <p className="obs-fine">{transportBits}</p>}
                  {socketTimingLines(c.socketTiming).map(line => <p className="obs-fine" key={line}>{line}</p>)}
                </div>

                <div>
                  <h4>{cCost != null ? `Tokens · ${dollars(cCost)}` : tk ? 'Tokens · cost unknown' : 'Tokens'}</h4>
                  {tk ? (
                    <table className="obs-mini"><tbody>
                      <tr><th scope="row">Fresh input</th><td className="obs-num">{count(freshInput)}</td></tr>
                      <tr><th scope="row">Read from cache</th><td className="obs-num">{count(tk.cached)}</td></tr>
                      {tk.cacheWrite != null && tk.cacheWrite > 0 && (
                        <tr><th scope="row">Written to cache</th><td className="obs-num">{count(tk.cacheWrite)}</td></tr>
                      )}
                      <tr>
                        <th scope="row">Output</th>
                        <td className="obs-num">
                          {count(tk.output)}
                          {tk.reasoning != null && tk.reasoning > 0 && <span className="obs-sub">{count(tk.reasoning)} reasoning</span>}
                        </td>
                      </tr>
                    </tbody></table>
                  ) : <p className="obs-fine">Not reported for this call.</p>}
                </div>

                <div>
                  <h4>Against usual</h4>
                  {comparedKeys.length > 0 ? (
                    <table className="obs-mini"><tbody>
                      {comparedKeys.map(k => {
                        const val = mine[k]!;
                        const u = cBase?.[k];
                        const slow = isSlow(val, u);
                        return <tr key={k}>
                          <th scope="row"><span className="obs-swatch" data-g={COMPARED_GROUP[k]} />{COMPARED_LABEL[k]}</th>
                          <td className="obs-num">{seconds(val)}</td>
                          <td className="obs-num obs-faint">{u == null ? '—' : seconds(u)}</td>
                          <td className="obs-num">{slow && u != null ? <span className="obs-delta obs-delta--bad">{(val / u).toFixed(1)}×</span> : ''}</td>
                        </tr>;
                      })}
                    </tbody></table>
                  ) : <p className="obs-fine">No timed parts recorded.</p>}
                  <p className="obs-fine">
                    Usual: median for call {c.index} of similar turns{cBase?.n ? `, from ${cBase.n} turns` : ' (needs at least 4 completed turns)'}.
                  </p>
                </div>
              </div>
            </article>;
          })}
        </div>
      </section>
    )}

    {/* What happened (Transcript) */}
    <section className="obs-card">
      <div className="obs-card__head">
        <div>
          <h2>What happened</h2>
          <p className="obs-desc">
            {hideText ? 'Captured text is hidden.' : !question && !answer
              ? 'Captured words expire after 24 hours. Times, sizes and counts stay for the journal’s retention window.'
              : 'In order, as Oko recorded it.'}
          </p>
        </div>
      </div>
      <ol className="obs-txs">
        <li className="obs-tx">
          <span className="obs-tx__ico" aria-hidden="true">
            {t.input === 'voice' ? <Mic size={14} /> : <Keyboard size={14} />}
          </span>
          <div>
            <span className="obs-tx__who">{t.input === 'voice' ? 'You said' : 'You typed'}</span>
            <p className={question ? '' : 'obs-faint'}>
              {question ?? (hideText ? 'Text hidden' : 'Text expired')}
              {question && text?.questionTruncated ? ' [truncated]' : ''}
            </p>
          </div>
        </li>

        {(t.prep?.captureMS != null || (t.images != null && t.images > 0)) && (
          <li className="obs-tx">
            <span className="obs-tx__ico" aria-hidden="true"><Camera size={14} /></span>
            <div>
              <span className="obs-tx__who">Screen capture</span>
              <p className="obs-fine">
                {[
                  t.images != null && t.images > 0 ? plural(t.images, 'screenshot') : null,
                  t.prep?.captureMS != null ? `captured in ${seconds(t.prep.captureMS)}` : null,
                ].filter(Boolean).join(' · ')}
                . The image itself is never kept.
              </p>
            </div>
          </li>
        )}

        {!hideText && text?.steps?.map((step, si) => (
          <li className="obs-tx" key={`step-${si}`}>
            <span className="obs-tx__ico" aria-hidden="true"><MessageSquare size={14} /></span>
            <div>
              <span className="obs-tx__who">Step {si + 1}</span>
              <p>{step}</p>
            </div>
          </li>
        ))}

        {t.calls.map(c => {
          const cmds = t.commands.filter(cmd => cmd.callIndex === c.index);
          const queries = !hideText ? (text?.searchQueries ?? []) : [];
          return [
            (c.webSearches ?? 0) > 0 && (
              <li className="obs-tx" key={`search-${c.index}`}>
                <span className="obs-tx__ico" aria-hidden="true"><Search size={14} /></span>
                <div>
                  <span className="obs-tx__who">Model call {c.index} · Web search</span>
                  <p className="obs-fine">
                    {plural(c.webSearches!, 'web search', 'web searches')} run inside OpenAI
                    {queries.length > 0 ? `: ${queries.join(' · ')}` : hideText ? ' (queries hidden).' : '.'}
                  </p>
                </div>
              </li>
            ),
            ...cmds.map((cmd, ci) => {
              const cmdText = !hideText ? text?.commands?.find(x => x.toolCallID === cmd.id) : null;
              return <li className="obs-tx" key={`cmd-${c.index}-${ci}`}>
                <span className="obs-tx__ico" aria-hidden="true">
                  {cmd.consent && cmd.startMS == null ? <Lock size={14} /> : <Terminal size={14} />}
                </span>
                <div>
                  <span className="obs-tx__who">Command {t.commands.indexOf(cmd) + 1}{cmdText?.description ? ` · ${cmdText.description}` : ''}</span>
                  {cmdText?.command && <pre className="obs-code">{cmdText.command}</pre>}
                  {cmd.consent && (
                    <p className="obs-fine">
                      Consent {cmd.consent.answer ?? 'asked'}
                      {cmd.consent.askedMS != null && cmd.consent.answeredMS != null
                        ? ` after ${seconds(cmd.consent.answeredMS - cmd.consent.askedMS)}` : ''}.
                    </p>
                  )}
                  {cmd.startMS != null && (
                    <p className="obs-fine">
                      {[
                        cmd.outcome ? friendly(cmd.outcome) : 'ran',
                        cmd.exitCode != null ? `exit ${cmd.exitCode}` : null,
                        cmd.endMS != null ? seconds(cmd.endMS - cmd.startMS) : null,
                        cmd.outputBytes != null ? `${bytes(cmd.outputBytes)}${cmd.outputTruncated ? ' (truncated)' : ''}` : null,
                      ].filter(Boolean).join(' · ')}
                    </p>
                  )}
                  {cmdText?.output && (
                    <details className="obs-raw">
                      <summary>Command output{cmdText.truncated ? ' (truncated)' : ''}</summary>
                      <pre className="obs-code">{cmdText.output}</pre>
                    </details>
                  )}
                </div>
              </li>;
            }),
          ];
        })}

        {t.commands.filter(cmd => cmd.callIndex == null).map((cmd, ci) => {
          const cmdText = !hideText ? text?.commands?.find(x => x.toolCallID === cmd.id) : null;
          return <li className="obs-tx" key={`cmd-unlinked-${ci}`}>
            <span className="obs-tx__ico" aria-hidden="true"><Terminal size={14} /></span>
            <div>
              <span className="obs-tx__who">Command{cmdText?.description ? ` · ${cmdText.description}` : ''}</span>
              {cmdText?.command && <pre className="obs-code">{cmdText.command}</pre>}
              <p className="obs-fine">
                {[
                  cmd.outcome ? friendly(cmd.outcome) : 'recorded',
                  cmd.exitCode != null ? `exit ${cmd.exitCode}` : null,
                  cmd.startMS != null && cmd.endMS != null ? seconds(cmd.endMS - cmd.startMS) : null,
                  cmd.outputBytes != null ? `${bytes(cmd.outputBytes)}${cmd.outputTruncated ? ' (truncated)' : ''}` : null,
                ].filter(Boolean).join(' · ')}
              </p>
            </div>
          </li>;
        })}

        {t.steers.map((st, si) => (
          <li className="obs-tx" key={`steer-${si}`}>
            <span className="obs-tx__ico" aria-hidden="true"><MessageSquare size={14} /></span>
            <div>
              <span className="obs-tx__who">Steered mid-turn{st.outcome ? ` · ${st.outcome}` : ''}</span>
              <p className="obs-fine">
                A follow-up question arrived {st.atMS != null ? `at ${seconds(st.atMS)}` : 'while this turn was running'} and was{' '}
                {st.outcome === 'sent' ? 'sent to the running turn.'
                  : st.outcome === 'queued' ? 'kept for the next turn.'
                  : st.outcome === 'dropped' ? 'dropped (not confirmed by the runtime).'
                  : 'forwarded as steering (outcome not recorded).'}
              </p>
            </div>
          </li>
        ))}

        {(t.answer || answer) && (
          <li className="obs-tx">
            <span className="obs-tx__ico" aria-hidden="true"><Volume2 size={14} /></span>
            <div>
              <span className="obs-tx__who">
                {t.outcome === 'cancelled' && t.stopped ? 'Answered, until you stopped it' : 'Answered'}
                {t.answer ? ` · first word at ${seconds(t.answer.shownMS)}` : ''}
              </span>
              <p className={answer ? '' : 'obs-faint'}>
                {answer ?? (hideText ? 'Text hidden' : 'Text expired')}
                {answer && text?.answerTruncated ? ' [truncated]' : ''}
              </p>
            </div>
          </li>
        )}

        {!hideText && text?.okoBlocks?.map((block, bi) => (
          <li className="obs-tx" key={`oko-block-${bi}`}>
            <span className="obs-tx__ico" aria-hidden="true"><Terminal size={14} /></span>
            <div>
              <span className="obs-tx__who">Canvas / Oko block {text.okoBlocks && text.okoBlocks.length > 1 ? `#${bi + 1}` : ''}</span>
              <pre className="obs-code">{block}</pre>
            </div>
          </li>
        ))}

        {t.actions.map((a, ai) => (
          <li className="obs-tx" key={`action-${ai}`}>
            <span className="obs-tx__ico" aria-hidden="true"><Check size={14} /></span>
            <div>
              <span className="obs-tx__who">On the Mac</span>
              <p>{actionLabel(a.kind, a.app)}</p>
              {a.ok != null && (
                <span className={`obs-status ${a.ok ? 'obs-status--ok' : 'obs-status--bad'}`}>
                  {a.ok ? <Check size={12} aria-hidden="true" /> : <X size={12} aria-hidden="true" />}
                  {a.ok ? 'Done' : 'Failed'}
                </span>
              )}
            </div>
          </li>
        ))}

        {t.outcome === 'failed' && (
          <li className="obs-tx">
            <span className="obs-tx__ico" aria-hidden="true"><X size={14} /></span>
            <div>
              <span className="obs-tx__who">Failed</span>
              <p>{t.failure ? friendly(t.failure) : 'The turn failed.'}</p>
            </div>
          </li>
        )}

        {t.outcome === 'unknown' && (
          <li className="obs-tx">
            <span className="obs-tx__ico" aria-hidden="true"><HelpCircle size={14} /></span>
            <div>
              <span className="obs-tx__who">Nothing after this</span>
              <p className="obs-fine">No end was recorded for this turn. See the evidence check below.</p>
            </div>
          </li>
        )}
      </ol>
    </section>

    {/* Evidence */}
    <section className="obs-card">
      <div className="obs-card__head">
        <div>
          <h2>Evidence</h2>
          <p className="obs-desc">
            {missingMap.size
              ? `${missingMap.size} of ${t.evidence.expected.length} expected events are missing.`
              : `All ${t.evidence.expected.length} expected events were recorded.`}
          </p>
        </div>
      </div>

      {missingMap.size > 0 && (
        <ul className="obs-ev obs-ev--missing">
          {[...missingMap.entries()].map(([ev, cause]) => (
            <li key={ev} className="is-missing">
              <X size={13} aria-hidden="true" />
              <code>{ev}</code>
              <span>{CAUSES[cause]}</span>
            </li>
          ))}
        </ul>
      )}

      {recordedExpected.length > 0 && (
        <details className="obs-raw">
          <summary>Show the {recordedExpected.length} recorded expected events</summary>
          <ul className="obs-ev">
            {recordedExpected.map(ev => (
              <li key={ev}><Check size={13} aria-hidden="true" /><code>{ev}</code></li>
            ))}
          </ul>
        </details>
      )}

      <details className="obs-raw">
        <summary>Recorded events ({t.events.length})</summary>
        <div className="obs-raw__bar">
          <button type="button" className={`obs-copy${copiedRaw === 'done' ? ' is-done' : ''}`} onClick={() => void copyRawEvents()}>
            {copiedRaw === 'done' ? <Check size={12} aria-hidden="true" /> : <Copy size={12} aria-hidden="true" />}
            {copiedRaw === 'done' ? 'Copied JSON' : 'Copy JSON'}
          </button>
        </div>
        <pre className="obs-code">{rawText || 'No events recorded.'}</pre>
      </details>

      <p className="obs-fine">
        Writer status: {list.writer.available
          ? `${droppedCount != null ? `${droppedCount} dropped records` : 'counters available'}`
          : 'status.json unavailable'}
        {t.outcome === 'unknown' ? ' · The launch ended without a clean stop.' : ''}
      </p>
    </section>
  </>;
}
