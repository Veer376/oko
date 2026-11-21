import { StrictMode, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createRoot } from 'react-dom/client';
import {
  Activity, AlignLeft, ArrowDown, ArrowLeftRight, ArrowRight,
  Check, CheckCircle2, ChevronDown, ChevronRight, CircleAlert, Clock3,
  Copy, Database, Eye, EyeOff, FileClock, Filter, Info, LockKeyhole,
  MessageSquare, MousePointer2, PauseCircle, Maximize2,
  Minimize2, Radio, RefreshCw, Search, ShieldCheck, TerminalSquare, Timer, XCircle,
} from 'lucide-react';
import { HarnessRunDetails } from './HarnessRunDetails';
import { ApiExplorer } from './ApiExplorer';
import { LifecycleExplorer } from './LifecycleExplorer';
import { tokenizeJavaScript } from './highlight';
import { ComparePage } from './turns/ComparePage';
import { LiveStrip } from './turns/LiveStrip';
import { OverviewPage } from './turns/OverviewPage';
import { TurnsList, inPeriod, type PeriodId } from './turns/TurnsList';
import { TurnPage } from './turns/TurnPage';
import { findRunningTurn, latestBuild, when } from './turns/model';
import type {
  CapturedToolContent, CapturedToolContentResult, CaptureHealth, CohortMetrics, Coverage, Outcome, Overview, TraceDetail, InteractionMessageDetail,
  TraceEvent, TraceListItem, TraceStage, TurnList, TurnSource, View,
} from './types';
import './style.css';
import './turns/turns.css';

const fetchJson = async <T,>(path: string, signal?: AbortSignal): Promise<T> => {
  const response = await fetch(path, { credentials: 'same-origin', signal, cache: 'no-store' });
  if (!response.ok) throw new Error(response.status === 401 ? 'Inspector session expired. Relaunch the local server.' :
    `Unable to read diagnostic data (${response.status}).`);
  return await response.json() as T;
};

const formatDuration = (ms: number | null, precision = 2): string =>
  ms === null ? '—' : ms >= 1000 ? `${(ms / 1000).toFixed(precision)} s` : `${ms.toFixed(ms < 10 ? 1 : 0)} ms`;
const shortId = (id: string): string => id.length > 12 ? id.slice(0, 8) : id;
const timeLabel = (value: string | null): string => {
  if (!value) return 'Time unavailable';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return 'Time unavailable';
  return new Intl.DateTimeFormat(undefined, { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' }).format(date);
};
const friendly = (value: string): string => value.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[_-]/g, ' ')
  .replace(/\b\w/g, c => c.toUpperCase());
const toolStatus = (verdict: string): string => /cancelled/.test(verdict) ? 'Cancelled' : /rejected/.test(verdict) ? 'Rejected' : /failed/.test(verdict) ? 'Failed' :
  /progress|pending/.test(verdict) ? 'Running' :
  /completed/.test(verdict) ? 'Completed · effect unverified' : 'Outcome unknown';

function statusName(outcome: Outcome): string {
  return ({ verified: 'Verified', unverified: 'Unverified', failed: 'Failed',
    interrupted: 'Interrupted', running: 'In progress', unknown: 'Unknown' })[outcome];
}

function Status({ outcome, small = false }: { outcome: Outcome; small?: boolean }) {
  const Icon = outcome === 'verified' ? CheckCircle2 : outcome === 'failed' ? XCircle :
    outcome === 'interrupted' ? PauseCircle : outcome === 'running' ? Radio : CircleAlert;
  return <span className={`status status-${outcome} ${small ? 'status-small' : ''}`}>
    <Icon size={small ? 13 : 14} aria-hidden="true" />{statusName(outcome)}</span>;
}

function CoverageLabel({ coverage }: { coverage: Coverage }) {
  return <span className={`coverage coverage-${coverage}`}>
    {coverage === 'complete' ? <Check size={12} /> : <CircleAlert size={12} />}
    {coverage === 'complete' ? 'Trace complete' : coverage === 'incomplete' ? 'Evidence gap' : 'Not assessed'}
  </span>;
}



type StatusFilter = 'all' | 'verified' | 'problems' | 'gaps';
type SourceFilter = 'all' | 'live' | 'p3';

function matchesTrace(item: TraceListItem, filter: StatusFilter, source: SourceFilter, query: string): boolean {
  if (source === 'live' && item.source !== 'live') return false;
  if (source === 'p3' && item.source === 'live') return false;
  if (filter === 'verified' && item.outcome !== 'verified') return false;
  if (filter === 'problems' && !['failed', 'interrupted', 'unknown'].includes(item.outcome)) return false;
  if (filter === 'gaps' && item.coverage === 'complete') return false;
  return `${item.title} ${item.interactionId} ${item.source} ${item.id}`.toLowerCase().includes(query.trim().toLowerCase());
}

/** Discoverable scroll affordance for macOS overlay-scrollbar environments. */
function usePaneScrollMore(dependencies: readonly unknown[]) {
  const ref = useRef<HTMLDivElement>(null);
  const [hasMore, setHasMore] = useState(false);
  useLayoutEffect(() => {
    const element = ref.current;
    if (!element) { setHasMore(false); return; }
    const update = () => setHasMore(element.scrollHeight - element.clientHeight - element.scrollTop > 24);
    update();
    // An inactive Chrome window may throttle animation frames; initialization
    // cannot rely on rAF or the first ResizeObserver callback alone.
    const fallback = window.setTimeout(update, 50);
    const observer = new ResizeObserver(update);
    observer.observe(element);
    for (const child of element.children) observer.observe(child);
    element.addEventListener('scroll', update, { passive: true });
    return () => {
      window.clearTimeout(fallback);
      observer.disconnect();
      element.removeEventListener('scroll', update);
    };
  }, [...dependencies]);
  return { ref, hasMore, down: () => ref.current?.scrollBy({ top: Math.max(200, ref.current.clientHeight * .85), behavior: 'auto' }) };
}

function TraceList({ items, selected, onSelect, filter, setFilter, source, setSource,
  query, setQuery, searchRef }: {
  items: TraceListItem[]; selected: string | null; onSelect: (id: string) => void;
  filter: StatusFilter; setFilter: (value: StatusFilter) => void;
  source: SourceFilter; setSource: (value: SourceFilter) => void;
  query: string; setQuery: (value: string) => void; searchRef: React.RefObject<HTMLInputElement | null>;
}) {
  const filtered = useMemo(() => items.filter(item => matchesTrace(item, filter, source, query)), [items, query, filter, source]);
  const { ref: listScrollRef, hasMore: listMore, down: listDown } = usePaneScrollMore([filtered.length, filter, source, query]);
  useEffect(() => { listScrollRef.current?.scrollTo({ top: 0 }); }, [filter, source, query]);
  return <section className="trace-list" aria-label="Interaction list">
    <div className="trace-search"><Search size={16} aria-hidden="true"/>
      <input ref={searchRef} type="search" aria-label="Search interaction IDs or task names"
        placeholder="Search interactions..." value={query} onChange={event => setQuery(event.target.value)}/>
      <span className="trace-search-count" aria-label={`${filtered.length} matching interactions`}>{filtered.length}</span></div>
    <details className="trace-filter-disclosure"><summary><Filter size={13} aria-hidden="true"/>Filters
      {(filter !== 'all' || source !== 'all') && <span className="trace-filter-active">Active</span>}
      <ChevronDown size={13} aria-hidden="true"/></summary>
    <div className="trace-filters">
      <label className="select-wrap"><span className="sr-only">Filter by status</span>
        <select value={filter} onChange={event => setFilter(event.target.value as StatusFilter)}>
          <option value="all">All outcomes</option><option value="verified">Verified</option>
          <option value="problems">Failures & stops</option><option value="gaps">Limited evidence</option>
        </select><ChevronDown size={14}/></label>
      <label className="select-wrap"><span className="sr-only">Filter by source</span>
        <select value={source} onChange={event => setSource(event.target.value as SourceFilter)}>
          <option value="all">All sources</option><option value="live">Live app</option><option value="p3">P3 baseline</option>
        </select><ChevronDown size={14}/></label>
    </div></details>
    <div className="trace-scroller" ref={listScrollRef} tabIndex={0} role="region" aria-label="Interactions, scroll for more">
      {filtered.length ? filtered.map(item => <button key={item.id} type="button"
        className={`trace-row ${selected === item.id ? 'trace-row-active' : ''}`}
        onClick={() => onSelect(item.id)} aria-current={selected === item.id ? 'true' : undefined}>
        <div className="trace-row-heading"><span className={`trace-marker marker-${item.outcome}`}/>
          <strong>{item.title}</strong><ChevronRight size={14} className="trace-arrow"/></div>
        <div className="trace-row-meta"><span>{timeLabel(item.timestamp)} · {shortId(item.interactionId)}</span>
          <span>{formatDuration(item.durationMs, 1)}</span></div>
        <div className="trace-row-tags"><span className={`row-mini-${item.outcome}`}>{statusName(item.outcome)}</span>
          {item.coverage === 'incomplete' ? <span className="coverage coverage-incomplete" title="Historical trace cannot be certified"><CircleAlert size={11}/> Evidence gap</span> :
          item.coverage === 'complete' ? <span className="coverage coverage-complete"><Check size={11}/> Trace complete</span> : null}</div>
      </button>) : <div className="empty-list"><Search size={24}/><strong>No matching traces</strong>
        <p>Try a different source, outcome or search term.</p>
        <button onClick={() => { setQuery(''); setFilter('all'); setSource('all'); }}>Clear filters</button></div>}
    </div>
    {listMore && <button type="button" className="pane-more list-more" onClick={listDown}
      aria-label="Scroll down in interactions"><ArrowDown size={13}/> More interactions</button>}
  </section>;
}

function EventRow({ event, max }: { event: TraceEvent; max: number }) {
  const width = event.durationMs !== null && max > 0 ? Math.max(2, (event.durationMs / max) * 100) : 0;
  return <div className="event-row">
    <div className="event-name"><span className={`event-origin ${event.source === 'CUA' ? 'event-cua' : ''}`}/>
      <span>{friendly(event.name)}</span>{event.phase && <span className="event-phase">{event.phase}</span>}</div>
    <div className="event-duration">
      {event.durationMs !== null && <span className="event-bar" style={{ width: `${width}%` }}/ >}
      <span>{formatDuration(event.durationMs, 1)}</span>
    </div>
    <div className="event-outcome">{event.outcome || '—'}</div>
  </div>;
}

function TraceStageCard({ stage, index, selected, onSelect }: {
  stage: TraceStage; index: number; selected: boolean; onSelect: () => void;
}) {
  const durations = stage.events.map(item => item.durationMs).filter((x): x is number => x !== null);
  const longest = durations.length ? Math.max(...durations) : null;
  const max = longest ?? 0;
  return <div className={`stage-card ${selected ? 'stage-selected' : ''}`}>
    <button type="button" className="stage-trigger" aria-expanded={selected} onClick={onSelect}>
      <div className="stage-index">{stage.observed ? <Check size={15}/> : <span>{index + 1}</span>}</div>
      <div className="stage-text"><strong>{stage.label}</strong><small>{stage.source}</small></div>
      <span className="stage-summary">{stage.events.length ? `${stage.events.length} events` : stage.id === 'effect' && stage.observed ? 'Fixture verified' : 'No observed events'}</span>
      <span className="stage-time">{formatDuration(longest, 1)}{longest !== null && <span className="stage-time-caption"> longest event</span>}</span>
      {selected ? <ChevronDown size={17}/> : <ChevronRight size={17}/ >}
    </button>
    {selected && <div className="stage-content">
      {stage.id === 'effect' ? <div className={`stage-effect ${stage.observed ? 'stage-effect-verified' : ''}`}>
        {stage.observed ? <CheckCircle2 size={19}/> : <CircleAlert size={19}/>}
        <div><strong>{stage.observed ? 'Independently verified desktop effect' : 'No independent effect oracle'}</strong>
          <p>{stage.observed ? 'The P3 fixture compared actual window state with the expected result.' : 'A completed tool or agent run cannot prove the intended desktop effect.'}</p></div>
      </div> : stage.events.length ? <>
        <div className="event-head"><span>EVENT</span><span>DURATION</span><span>RESULT</span></div>
        <div className="event-table">{stage.events.slice(0, 100).map((event, idx) => <EventRow key={`${event.name}-${idx}`} event={event} max={max}/>)}</div>
        {stage.events.length > 100 && <p className="subtle-note">Showing first 100 sanitized events in this stage.</p>}
      </> : <p className="empty-stage">No source events were observed for this stage. This is not evidence that it never ran.</p>}
    </div>}
  </div>;
}

function LiveActivityPanel({ activity }: { activity: NonNullable<TraceDetail['liveActivity']> }) {
  const [clock, setClock] = useState(Date.now());
  useEffect(() => {
    if (activity.terminal) return;
    const timer = window.setInterval(() => setClock(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, [activity.terminal]);
  const relative = (iso: string | null) => iso && Number.isFinite(Date.parse(iso))
    ? formatDuration(Math.max(0, clock - Date.parse(iso)), 0) : 'not recorded';
  const readable = (ms: number) => ms >= 60000
    ? `${Math.floor(ms / 60000)}m ${Math.floor((ms % 60000) / 1000)}s` : `${Math.floor(ms / 1000)}s`;
  return <section className="live-activity" aria-label="Live interaction activity" aria-live="off">
    <div className="live-activity-title"><span className={activity.terminal?'live-observed-dot':'live-active-dot'}/>
      <strong>{activity.phase}</strong><span className="live-source">APP JOURNAL</span></div>
    <p>{activity.explanation}</p>
    <div className="live-metrics">
      <span><Clock3 size={13}/>{activity.startedAt ? (activity.terminal?'Started ':'Elapsed ')+
        (activity.terminal?timeLabel(activity.startedAt):relative(activity.startedAt)) : 'Start unknown'}</span>
      <span>Last event {activity.terminal?timeLabel(activity.lastEventAt):`${relative(activity.lastEventAt)} ago`}</span>
      <span>{activity.toolCalls} calls · {activity.completedTools} completed · <b className={activity.failedTools?'live-failed':''}>{activity.failedTools} failed</b></span>
    </div>
    {activity.acknowledgedAt && <div className="live-signal-gap"><Timer size={14}/>
      {activity.modelSignalGapMs !== null
        ? <>First model/tool event <strong>{readable(activity.modelSignalGapMs)}</strong> after turn acknowledgment.</>
        : activity.terminal ? 'No first model/tool event was retained.' :
          <>No model/tool event observed yet; acknowledged {relative(activity.acknowledgedAt)} ago.</>}
      <span>This is an observed gap, not a diagnosis of model-provider latency.</span>
    </div>}
    {activity.activeToolId && <div className="live-pending"><Radio size={13}/>
      Tool {shortId(activity.activeToolId)} pending for {relative(activity.activeToolStartedAt)}; no completion yet recorded.
    </div>}
  </section>;
}

function CodePreview({ value, language = 'javascript' }: { value: string; language?: 'javascript' | 'json' | 'text' }) {
  // Plain React text nodes only; highlighted code is never injected or executed.
  const tokens = language==='text' ? null : tokenizeJavaScript(value);
  return <pre className={`inspector-code inspector-${language}`}><code>{tokens ? tokens.map(({token,kind}, index) =>
    <span key={index} className={kind ? `code-${kind}` : undefined}>{token}</span>) : value}</code></pre>;
}

function ToolTextPreview({value}:{value:string}) {
  if (value.length <= 40_000 && /^[\s]*[{\[]/.test(value)) {
    try { return <CodePreview language="json" value={JSON.stringify(JSON.parse(value),null,2)}/>; }
    catch { /* It is a textual response, not necessarily JSON. */ }
  }
  return <CodePreview language="text" value={value}/>;
}

// The entire expanded tool is one scrollable, selectable surface. Code comes
// first; output follows directly, with no redundant input/output headings.
function CapturedCallDetails({ call }: { call: CapturedToolContent | undefined }) {
  if (!call) return <div className="ao-tool-scroll"><p className="tool-content-notice">Tool values unavailable in retained diagnostics.</p></div>;
  const code = typeof call.arguments?.code === 'string' ? call.arguments.code : null;
  const otherArgs = call.arguments ? Object.fromEntries(Object.entries(call.arguments).filter(([key]) => key !== 'code')) : null;
  const input = code ?? (call.arguments ? JSON.stringify(call.arguments, null, 2) : null);
  return <div className="ao-tool-scroll" role="region" tabIndex={0} aria-label="Scrollable tool input and result">
    {input ? <div className="ao-code-container"><CodePreview value={input} language={code ? 'javascript' : 'json'}/>
      <button type="button" className="ao-copy-code" onClick={()=>void navigator.clipboard.writeText(input)} title="Copy tool input" aria-label="Copy tool input"><Copy size={13}/></button>
    </div> : <p className="tool-content-notice">Input values not retained.</p>}
    {code && otherArgs && Object.keys(otherArgs).length > 0 && <CodePreview language="json" value={JSON.stringify(otherArgs,null,2)}/>}
    {call.response ? <div className="ao-tool-output">
      <div className="ao-result-state"><span className={call.response.success === false ? 'ao-result-failed' : call.response.success === true ? 'ao-result-success' : ''}>
        {call.response.success === true ? <Check size={12}/> : call.response.success === false ? <CircleAlert size={12}/> : <Info size={12}/>}
        {call.response.success === true ? 'Completed' : call.response.success === false ? 'Failed' : 'Outcome unavailable'}</span></div>
      {call.response.error && <div className="inspector-error"><CircleAlert size={14}/>{call.response.error}</div>}
      {call.response.contentItems.filter(item=>item.type==='text').map((item,i)=><ToolTextPreview key={i} value={item.text || ''}/>)}
      {call.response.contentItems.some(item=>item.type!=='text') && <p className="tool-content-notice">
        {call.response.contentItems.filter(item=>item.type!=='text').length} non-text item(s) omitted (image/file bytes are not stored).</p>}
      {call.response.itemsOmitted && <p className="tool-content-notice">Output truncated by retention limits.</p>}
    </div> : <p className="tool-content-notice">No tool result retained yet.</p>}
  </div>;
}

function Detail({ id, trace, loading, error }: { id: string | null; trace: TraceDetail | null; loading: boolean; error: string | null }) {
  const [tab, setTab] = useState<'timeline' | 'tools' | 'evidence'>('timeline');
  const [stage, setStage] = useState('cua');
  const [showMissing, setShowMissing] = useState(false);
  const [expandedTool, setExpandedTool] = useState<string | null>(null);
  const [copyState, setCopyState] = useState<'idle' | 'copied' | 'failed'>('idle');
  const [captured, setCaptured] = useState<CapturedToolContentResult | null>(null);
  const [capturedStatus, setCapturedStatus] = useState<'idle' | 'loading' | 'loaded' | 'error'>('idle');
  const [capturedError, setCapturedError] = useState<string | null>(null);
  const [captureRefresh, setCaptureRefresh] = useState(0);
  const [messages, setMessages] = useState<InteractionMessageDetail | null>(null);
  const [messagesError, setMessagesError] = useState<string | null>(null);
  const [messageRefresh, setMessageRefresh] = useState(0);
  const captureAbort = useRef<AbortController | null>(null);
  const { ref: scrollRef, hasMore: detailMore, down: detailDown } = usePaneScrollMore([id, tab, stage, expandedTool, trace, loading]);
  useEffect(() => {
    captureAbort.current?.abort(); setCaptured(null); setCapturedError(null); setCapturedStatus('idle');
    setMessages(null); setMessagesError(null); setMessageRefresh(0);
    setTab('timeline'); setStage('cua'); setShowMissing(false); setExpandedTool(null); setCopyState('idle');
    return () => captureAbort.current?.abort();
  }, [id]);
  useEffect(() => {
    if (!trace || trace.trace.id !== id) return;
    const first = trace.stages.find(x => x.id === 'cua' && x.observed) ||
      trace.stages.find(x => x.id === 'codex' && x.observed) ||
      trace.stages.find(x => x.observed);
    setStage(first?.id ?? '');
  }, [id, trace?.trace.id]);
  useEffect(() => { scrollRef.current?.scrollTo({ top: 0 }); }, [id]);
  useEffect(() => {
    if (tab !== 'tools' || !id?.startsWith('live-') || trace?.trace.id !== id) return;
    const controller = new AbortController();
    setMessagesError(null);
    void fetchJson<InteractionMessageDetail>(`/api/traces/${id}/messages`,controller.signal)
      .then(value=>{if(!controller.signal.aborted)setMessages(value);})
      .catch(reason=>{if(!controller.signal.aborted)setMessagesError(reason instanceof Error?reason.message:'Message unavailable');});
    return ()=>controller.abort();
  },[id,tab,trace?.trace.id,messageRefresh]);
  // Read correlated payloads as soon as Agent Observability is opened.
  // Requests remain authenticated, same-origin and scoped to this live trace.
  useEffect(() => {
    if (tab !== 'tools' || !id?.startsWith('live-') || trace?.trace.id !== id) return;
    const controller = new AbortController();
    captureAbort.current = controller;
    setCaptured(null); setCapturedError(null); setCapturedStatus('loading');
    void (async () => {
      try {
        const result = await fetchJson<CapturedToolContentResult>(`/api/traces/${id}/tool-content`, controller.signal);
        if (!controller.signal.aborted) { setCaptured(result); setCapturedStatus('loaded'); }
      } catch (cause) {
        if (!controller.signal.aborted) {
          setCapturedError(cause instanceof Error ? cause.message : 'Tool details unavailable');
          setCapturedStatus('error');
        }
      }
    })();
    return () => controller.abort();
  }, [id, tab, trace?.trace.id, captureRefresh]);
  // Overview tool leaves set expandedTool before switching tabs; bring the
  // selected row into view without opening any other calls automatically.
  useEffect(() => {
    if (tab !== 'tools' || !expandedTool) return;
    const frame = window.requestAnimationFrame(() => {
      scrollRef.current?.querySelector('.ao-tool-open')?.scrollIntoView({block:'nearest'});
    });
    return () => window.cancelAnimationFrame(frame);
  }, [tab,expandedTool,trace?.trace.id]);
  if (loading) return <div className="detail-body status-placeholder"><RefreshCw className="spin" size={24}/>Loading diagnostic trace…</div>;
  if (error) return <div className="detail-body status-placeholder"><CircleAlert size={25}/><strong>Unable to load trace</strong><p>{error}</p></div>;
  if (!trace) return <div className="detail-body status-placeholder"><AlignLeft size={26}/><strong>Select an interaction</strong><p>Choose a trace to inspect its execution path and evidence.</p></div>;
  const t = trace.trace;
  const toolTiming = new Map(trace.observability?.tools.map(timing=>[timing.id.toLowerCase(),timing]) ?? []);
  const orderedTools = trace.tools.map((tool,index)=>({tool,index,start:Date.parse(toolTiming.get(tool.id.toLowerCase())?.startedAt ?? '')}))
    .sort((a,b)=>Number.isFinite(a.start)&&Number.isFinite(b.start) ? a.start-b.start||a.index-b.index :
      Number.isFinite(a.start) ? -1 : Number.isFinite(b.start) ? 1 : a.index-b.index)
    .map(item=>item.tool);
  const copy = () => {
    void navigator.clipboard.writeText(t.interactionId)
      .then(() => { setCopyState('copied'); window.setTimeout(() => setCopyState('idle'), 1800); })
      .catch(() => setCopyState('failed'));
  };
  return <section className="detail" aria-label="Selected trace">
    <div className="detail-header">
      <div className="detail-name-row"><div className="detail-name-group"><h2>{t.title}</h2>
          <span className="detail-uuid" title={t.interactionId}>{shortId(t.interactionId)} · {t.source === 'live' ? 'Live' : 'P3 evaluation'}</span></div>
        <button type="button" className="copy-btn" onClick={copy} title="Copy interaction UUID" aria-label="Copy interaction ID">
          {copyState === 'copied' ? <Check size={15}/> : copyState === 'failed' ? <CircleAlert size={15}/> : <Copy size={15}/ >}
          {copyState === 'copied' ? 'Copied' : copyState === 'failed' ? 'Copy unavailable' : 'Copy ID'}</button></div>
      <div className="detail-badges"><Status outcome={t.outcome}/><CoverageLabel coverage={t.coverage}/>
        {t.durationMs !== null && <span className="detail-inline-stat"><Clock3 size={13}/>{formatDuration(t.durationMs)} <span>({t.durationKind})</span></span>}
        <span className="detail-inline-stat">{t.toolCount} {trace.harnessRuns?.length ? 'local ' : ''}tool {t.toolCount === 1 ? 'call' : 'calls'}</span>
        <span className="header-source">{timeLabel(t.timestamp)}</span></div>
    </div>
    <div className="tabs detail-tabs" role="tablist" aria-label="Trace detail sections">
      {([['timeline','Overview'],['tools','Agent Observability'],['evidence','Evidence']] as const).map(([value,label]) =>
        <button key={value} type="button" role="tab" aria-selected={tab===value} className={tab===value?'tab-active':''} onClick={()=>setTab(value)}>{label}</button>)}
    </div>
    <div className="detail-scroll" ref={scrollRef} tabIndex={0} role="region" aria-label="Trace details, scroll for more">
      {tab === 'timeline' && trace.liveActivity && !trace.observability && <LiveActivityPanel activity={trace.liveActivity}/>}
      {t.coverage === 'incomplete' && <div className="trace-warning"><CircleAlert size={15}/>
        <span>{t.source==='live' ? 'App lifecycle and Computer Use tool events are available. Native backend coverage is not certified for this interaction.' : 'Historical evidence incomplete; this does not establish an action failure.'}</span></div>}
      <details className="trace-explanation"><summary><Info size={14}/> Why this status?<ChevronDown size={14}/></summary>
        <p>{trace.interpretation}</p>
        {trace.reasons.length > 0 && <code>{trace.reasons.join(' · ')}</code>}
        <p className="explanation-clock">{trace.clockNote}</p>
      </details>
      {tab === 'timeline' && <div className="timeline-tab">
        <LifecycleExplorer key={trace.trace.id} lifecycle={trace.lifecycle} observability={trace.observability}
          onInspectTool={toolID=>{setExpandedTool(toolID.toLowerCase());setTab('tools');}}/>
        <details className="obs-technical"><summary>Technical event log (advanced)</summary>
          <div className="timeline-heading"><strong>Recorded stages</strong><span>{trace.stages.filter(x=>x.observed).length} / {trace.stages.length} observed</span>
            {trace.stages.some(x=>!x.observed) && <button type="button" className="missing-toggle" onClick={()=>setShowMissing(v=>!v)}>
              {showMissing ? 'Hide unavailable' : 'Show unavailable'}<ChevronDown size={13}/></button>}</div>
          <div className="timeline-stages">{trace.stages.filter(x=>showMissing||x.observed).map((item,index) =>
            <TraceStageCard key={item.id} stage={item} index={index} selected={stage===item.id}
              onSelect={()=>setStage(stage===item.id?'':item.id)}/>)}</div>
        </details>
      </div>}
      {tab === 'tools' && <div className="ao-timeline">
        <header className="ao-heading">
          <div><h3>Agent execution</h3><p>Request, observed activity and tool calls</p></div>
          <div className="ao-head-stats">
            <span title="Turn acknowledgment to recorded completion"><Clock3 size={13}/> {formatDuration(trace.observability?.agentWindowMs ?? null,1)} agent</span>
            <span title="Union of overlapping tool intervals">{formatDuration(trace.observability?.toolWallMs ?? null,1)} tools</span>
            <span>{trace.tools.length} {trace.tools.length===1?'call':'calls'}</span>
            {t.source==='live' && <button type="button" onClick={()=>{setCaptureRefresh(v=>v+1);setMessageRefresh(v=>v+1);}}
              title="Refresh tool and message details" aria-label="Refresh agent observability"
              disabled={capturedStatus==='loading'}><RefreshCw size={14} className={capturedStatus==='loading'?'spin':''}/></button>}
          </div>
        </header>
        <div className="ao-stream">
          <section className="ao-message ao-request">
            <div className="ao-stream-glyph"><MessageSquare size={15}/></div>
            <div className="ao-stream-content"><div className="ao-stream-title"><strong>Prompt</strong></div>
              {messages?.request ? <pre tabIndex={0} className="ao-message-scroll">{messages.request}{messages.requestTruncated?'\n[Truncated]':''}</pre>
                : <p className="ao-muted">{messagesError || (t.source!=='live' ? 'Original prompt unavailable in historical fixture.' : messages===null ? 'Loading recorded prompt…' : 'Prompt not retained for this interaction.')}</p>}
            </div>
          </section>
          <div className="ao-activity"><span className="ao-stream-glyph"><Activity size={14}/></span>
            <span>{trace.observability?.agentWindowMs != null || trace.observability?.inputToAckMs != null ? 'Turn acknowledged' : 'Agent activity'}</span>
            <span className="ao-activity-time">{trace.observability?.acknowledgeToFirstSignalMs == null ? 'First activity timing unavailable' :
              `First activity ${formatDuration(trace.observability.acknowledgeToFirstSignalMs,1)} later`}</span>
          </div>
          {trace.harnessRuns?.map((run, index) => <HarnessRunDetails key={index} run={run}/>)}
          {capturedError && <div className="inspector-error"><CircleAlert size={15}/>{capturedError}</div>}
          {t.source!=='live' && <p className="ao-muted">Historical fixture: tool code and text results were not retained.</p>}
          {orderedTools.map((tool,index)=>{
            const timing=toolTiming.get(tool.id.toLowerCase());
            const call=captured?.calls.find(item=>item.toolCallID.toLowerCase()===tool.id.toLowerCase());
            const code=typeof call?.arguments?.code==='string' ? call.arguments.code : null;
            const name = call?.name ?? (tool.events.some(event => event.name.startsWith('harness')) ? 'Command' : undefined);
            const preview=code || (call?.arguments ? JSON.stringify(call.arguments) : null);
            const open=expandedTool===tool.id;
            const failed=call?.response?.success===false || /failed|rejected/.test(tool.verdict);
            return <article key={tool.id} className={`ao-tool ${open?'ao-tool-open':''}`} data-tool-id={tool.id}>
              <button type="button" className="ao-tool-trigger" onClick={()=>setExpandedTool(open?null:tool.id)}
                aria-expanded={open} aria-label={`${name || 'Tool call'} · ${formatDuration(timing?.durationMs??null,1)} · ${open?'Collapse':'Expand'}`}>
                <span className="ao-tool-icon"><TerminalSquare size={16}/></span>
                <span className="ao-tool-heading">
                  <strong>{name || `Tool call ${index+1}`}</strong>
                  <span className="ao-tool-preview">{preview ? preview.replace(/\s+/g,' ').slice(0,170) : shortId(tool.id)}</span>
                </span>
                <span className="ao-tool-time">{formatDuration(timing?.durationMs??null,1)}</span>
                <span className={`ao-tool-dot ${failed?'ao-tool-dot-failed':timing?.outcome==='completed'?'ao-tool-dot-complete':''}`}
                  title={toolStatus(tool.verdict)}/>
                {open?<ChevronDown size={15}/>:<ChevronRight size={15}/>}
              </button>
              {open && <div className="ao-tool-expanded">
                {name === 'Command' && <p className="ao-muted">{toolStatus(tool.verdict)}</p>}
                {timing?.executionMs != null && <div className="ao-execution-note">Wall {formatDuration(timing.durationMs,1)} <span>·</span> Execution {formatDuration(timing.executionMs,1)}</div>}
                {capturedStatus==='loading' ? <p className="ao-muted">Loading tool details…</p>
                  : <CapturedCallDetails call={call}/>}
                <details className="ao-debug">
                  <summary>Technical events · {tool.events.length}</summary>
                  <div className="tool-links"><span className={tool.appObserved?'linked':'unlinked'}>{tool.appObserved?<Check size={13}/>:<CircleAlert size={13}/>} App record</span>
                    <ArrowLeftRight size={13}/><span className={tool.backendObserved?'linked':'unlinked'}>{tool.backendObserved?<Check size={13}/>:<CircleAlert size={13}/>} Backend record</span></div>
                  {tool.events.slice(0,65).map((e,i)=><div className="tool-event" key={`${e.name}-${i}`}>
                    <span className="tool-event-source">{e.source}</span><strong>{friendly(e.name)}</strong>
                    <span>{formatDuration(e.durationMs,1)}</span><span>{e.outcome||'—'}</span></div>)}
                  {tool.events.length>65 && <p className="subtle-note">Further records omitted.</p>}
                </details>
              </div>}
            </article>;
          })}
          {!trace.tools.length && <div className="ao-empty"><TerminalSquare size={16}/> No correlated local tool calls recorded.</div>}
          <section className="ao-message ao-reply">
            <div className="ao-stream-glyph"><CheckCircle2 size={15}/></div>
            <div className="ao-stream-content"><div className="ao-stream-title"><strong>Agent response</strong></div>
              {messages?.response ? <pre className="ao-message-scroll" tabIndex={0}>{messages.response}{messages.responseTruncated?'\n[Truncated]':''}</pre>
                : <p className="ao-muted">{messagesError || (messages===null && t.source==='live' ? 'Loading recorded response…' : 'No final response retained.')}</p>}
            </div>
          </section>
        </div>
        {t.source==='live' && <p className="ao-retention-note">Local, redacted, bounded diagnostic evidence. Tool completion does not verify the desktop effect.</p>}
      </div>}
      {tab === 'evidence' && <div className="evidence-tab">
        <div className="section-heading"><div><h3>Evidence & provenance</h3><p>Source identifiers only — captured content is never loaded</p></div><ShieldCheck size={19}/></div>
        <div className="evidence-table">{trace.evidence.map(item=><div key={item.label} className="evidence-line">
          <span>{item.label}</span><code>{item.value}</code></div>)}</div>
        <div className="evidence-notice"><LockKeyhole size={18}/><div><strong>Metadata-only inspection</strong>
          <p>This section contains no private payloads. Captured prompts and tool text are available only in the authenticated Agent Observability detail view; microphone recordings and screenshot bytes are not retained.</p></div></div>
      </div>}
    </div>
    {detailMore && <button type="button" className="pane-more detail-more" onClick={detailDown}
      aria-label="Scroll down in trace details"><ArrowDown size={13}/> More details</button>}
  </section>;
}

function TraceExplorer({ data, onRefresh, refreshing, error }: { data: Overview; onRefresh: () => void; refreshing: boolean; error: string|null }) {
  const [selected, setSelected] = useState<string|null>(null);
  const [focused, setFocused] = useState(false);
  const [detail, setDetail] = useState<TraceDetail|null>(null);
  const [loading, setLoading] = useState(false);
  const [detailError, setDetailError] = useState<string|null>(null);
  const [filter, setFilter] = useState<StatusFilter>('all');
  const [source, setSource] = useState<SourceFilter>('all');
  const [query, setQuery] = useState('');
  const searchRef = useRef<HTMLInputElement>(null);
  const revealAfterSelection = useRef<string | null>(null);
  const visible = useMemo(() => data.traces.filter(item => matchesTrace(item, filter, source, query)), [data.traces, filter, source, query]);
  useEffect(() => {
    if (!visible.some(item => item.id === selected)) {
      const next = visible[0]?.id ?? null;
      if (next !== selected) setSelected(next);
    }
  }, [visible, selected]);
  useEffect(() => {
    if (!selected) { setLoading(false); setDetail(null); setDetailError(null); return; }
    const control = new AbortController();
    setLoading(detail?.trace.id !== selected); setDetailError(null);
    let pending = false;
    const update = async () => {
      // Initial selection must load even when a browser tab is backgrounded.
      // Only periodic refreshes may be visibility-gated.
      if (pending || control.signal.aborted) return;
      pending = true;
      try {
        const value = await fetchJson<TraceDetail>(`/api/traces/${encodeURIComponent(selected)}`, control.signal);
        if (!control.signal.aborted) { setDetail(value); setLoading(false); setDetailError(null); }
      } catch (err) {
        if (!control.signal.aborted) { setLoading(false); setDetailError(err instanceof Error ? err.message : 'Read failed'); }
      } finally { pending = false; }
    };
    void update();
    const timer = selected.startsWith('live-') ? window.setInterval(() => { if (!document.hidden) void update(); }, 3000) : null;
    return () => { control.abort(); if (timer !== null) window.clearInterval(timer); };
  }, [selected, data.generatedAt]);
  useEffect(() => {
    const handle = (event: KeyboardEvent) => {
      if ((event.metaKey||event.ctrlKey) && event.key.toLowerCase()==='k') { event.preventDefault();searchRef.current?.focus(); }
      if (event.key==='Escape' && document.activeElement===searchRef.current) { setQuery('');searchRef.current?.blur(); }
    };
    window.addEventListener('keydown',handle);return()=>window.removeEventListener('keydown',handle);
  }, []);
  useLayoutEffect(() => {
    if (revealAfterSelection.current !== selected || !selected || loading || detail?.trace.id !== selected) return;
    revealAfterSelection.current = null;
    document.querySelector('.detail')?.scrollIntoView({ behavior: 'auto', block: 'start' });
  }, [selected, loading, detail]);
  const selectTrace = (id: string) => {
    if (window.matchMedia('(max-width: 900px)').matches) {
      revealAfterSelection.current = id;
      if (id === selected && detail?.trace.id === id && !loading) {
        revealAfterSelection.current = null;
        document.querySelector('.detail')?.scrollIntoView({ behavior: 'auto', block: 'start' });
      }
    }
    setSelected(id);
  };
  return <div className="view-wrap trace-page">
    <header className="inspector-toolbar"><div className="inspector-toolbar-title">
      <h1>Interactions</h1><span>{data.traces.length} records</span></div>
      <div className="inspector-toolbar-actions">
        <button className="inspector-tool-button" type="button" onClick={()=>setFocused(v=>!v)}
          title={focused?'Show interaction list':'Expand trace details'} aria-label={focused?'Show interaction list':'Expand trace details'}>
          {focused?<Minimize2 size={16}/>:<Maximize2 size={16}/>}<span>{focused?'Show list':'Expand trace'}</span>
        </button>
        <button className="inspector-tool-button refresh-tool" type="button" onClick={onRefresh} disabled={refreshing}
          title="Refresh diagnostics" aria-label="Refresh diagnostics"><RefreshCw size={16} className={refreshing?'spin':''}/></button>
      </div></header>
    {error && <div className="inline-error"><CircleAlert size={17}/>{error}</div>}
    {data.warnings.map(warning=><div className="inline-warning" key={warning}><CircleAlert size={16}/>{warning}</div>)}
    <div className={`workspace ${focused?'workspace-focused':''}`}><TraceList items={data.traces} selected={selected} onSelect={selectTrace}
      filter={filter} setFilter={setFilter} source={source} setSource={setSource}
      query={query} setQuery={setQuery} searchRef={searchRef}/>
      <Detail id={selected} trace={detail} loading={loading} error={detailError}/></div>
  </div>;
}

function CohortCard({ cohort, onSelect, source }: { cohort: CohortMetrics; onSelect: (v: View)=>void; source: string }) {
  const [showMethod, setShowMethod] = useState(false);
  const fullyVerified = cohort.attempted > 0 && cohort.complete === cohort.attempted && cohort.passed === cohort.attempted;
  const percentage = cohort.attempted > 0 ? Math.round(100 * cohort.passed / cohort.attempted) : null;
  return <div className="cohort-card"><div className="cohort-head"><div><span className="cohort-label">P3 / SIGNED BASELINE</span>
    <h3>{cohort.name}</h3><p>{cohort.latencyEndpoint}</p></div><span className={`cohort-complete ${fullyVerified ? '' : 'cohort-review'}`}>
      {fullyVerified ? <CheckCircle2 size={15}/> : <CircleAlert size={15}/>}{fullyVerified ? 'Fully verified' : 'Review cohort'}</span></div>
    <div className="cohort-stats"><div><strong>{cohort.passed}/{cohort.attempted}</strong><span>Tasks passed</span></div>
      <div><strong>{cohort.complete}/{cohort.attempted}</strong><span>Complete traces</span></div>
      <div><strong>{cohort.p50.toFixed(2)} s</strong><span>p50 latency</span></div>
      <div><strong>{cohort.p95.toFixed(2)} s</strong><span>p95 latency</span></div></div>
    <div className="cohort-scale"><div><span>VERIFIED TASKS</span><span>{percentage === null ? '—' : `${percentage}%`}</span></div>
      <div className="cohort-progress"><span style={{width:`${cohort.attempted ? 100*cohort.passed/cohort.attempted:0}%`}}/></div></div>
    <div className="cohort-footer"><button onClick={()=>setShowMethod(!showMethod)} className="text-btn">
      <Info size={15}/>{showMethod?'Hide methodology':'Measurement details'}<ChevronDown size={14}/></button>
      <button className="text-btn text-link" onClick={()=>onSelect('traces')}>Inspect traces <ArrowRight size={14}/></button></div>
    {showMethod && <p className="cohort-explanation">These numbers apply only to the {cohort.attempted} {source} tasks. The p50 and p95 reflect <strong>{cohort.latencyEndpoint.toLowerCase()}</strong>, not a combined agent-stage duration. They are not a production-wide success estimate.</p>}
  </div>;
}

function Evaluations({ data, onSelect }: { data: Overview; onSelect: (view: View)=>void }) {
  return <div className="view-wrap evaluations-view"><header className="view-header"><div><div className="eyebrow">OBSERVABILITY / EVALUATION</div>
    <h1>Evaluation baseline</h1><p>Repeatable measurements from the signed P3 cohort.</p></div>
    <span className="scope-pill"><Database size={15}/> Fixed candidate · 2026-11-04</span></header>
    <div className="method-warning"><Info size={19}/><div><strong>Scope matters</strong><p>{data.summary ? `${data.summary.attempted} controlled trials` : 'Controlled trials'} on a disposable fixture do not establish a population-wide task success rate. Latency endpoints vary by cohort and are deliberately not pooled.</p></div></div>
    <div className="cohort-stack">{data.cohorts.length ? data.cohorts.map((c,i)=><CohortCard key={c.name} cohort={c} onSelect={onSelect} source={i===0?'repeated action':'distinct workflow'}/>) :
      <div className="simple-empty">No saved P3 evaluation scorecard was found.</div>}</div>
    <div className="method-panels"><div><div className="method-icon"><MousePointer2 size={20}/></div><h3>Independent oracle</h3>
      <p>The desktop fixture state—not Codex’s answer or a tool completion receipt—determines whether a task passed.</p></div>
      <div><div className="method-icon"><FileClock size={20}/></div><h3>Evidence completeness</h3>
      <p>Trace coverage is measured separately from task success. Incomplete records stay visibly incomplete.</p></div>
      <div><div className="method-icon"><Timer size={20}/></div><h3>Unmixed timing</h3>
      <p>Process-local spans are never added as if clocks were synchronized. Cohorts retain their original endpoints.</p></div></div>
  </div>;
}

function Capture({ health, onRefresh, refreshing }: { health: CaptureHealth; onRefresh:()=>void; refreshing:boolean }) {
  const failures = health.counters.some(x=>x.value !== null && x.value>0);
  const observedCounters = health.counters.some(x=>x.value !== null);
  const uncertain = !health.available || !observedCounters || health.stale === true;
  const captureTitle = !health.available ? 'Status unavailable' : health.stale === true ? 'Capture status is stale' :
    !observedCounters ? 'Capture counters unavailable' : failures ? 'Capture issues recorded' : 'No errors in available counters';
  return <div className="view-wrap capture-view"><header className="view-header"><div><div className="eyebrow">OBSERVABILITY / SOURCES</div>
    <h1>Capture health</h1><p>Monitor local journal availability and recording integrity.</p></div>
    <button className="button button-secondary" onClick={onRefresh} disabled={refreshing}>
      <RefreshCw size={16} className={refreshing?'spin':''}/> Refresh status</button></header>
    <div className="health-hero"><div className={`health-symbol ${uncertain?'health-unknown':failures?'health-warning':'health-good'}`}>
      {!uncertain&&!failures?<ShieldCheck size={26}/>:<CircleAlert size={26}/>}</div>
      <div><span>OKO DIAGNOSTIC WRITER</span><h2>{captureTitle}</h2>
        <p>Source counters reflect the app writer, not completeness of every historical trace.</p></div>
      <div className="health-source"><span className="source-label">SOURCE</span><strong>Local Oko</strong>
        <small>{health.available?'Metadata journal':'Missing status file'}</small></div></div>
    <div className="health-section-title"><h3>Recording counters</h3><span>From app status.json</span></div>
    <div className="health-grid">{health.counters.map(x=><div className="health-counter" key={x.label}>
      <span>{x.label}</span><strong className={x.value!==null&&x.value>0?'caution':''}>{x.value??'—'}</strong>
      <small>{x.value===null?'Unavailable':x.value===0?'No reported issues':'Review source records'}</small></div>)}</div>
    <div className="health-details"><div><div className="section-heading"><div><h3>Active source identity</h3><p>Metadata only, no sensitive runtime data</p></div></div>
      <div className="evidence-line"><span>App launch</span><code>{health.launchId??'Unavailable'}</code></div>
      <div className="evidence-line"><span>Build UUID</span><code>{health.buildId??'Unavailable'}</code></div>
      <div className="evidence-line"><span>Reported stale</span><code>{health.stale===null?'Not reported':health.stale?'Yes':'No'}</code></div>
      <div className="evidence-line"><span>Backend journals</span><code>{health.backendStatus}</code></div>
    </div></div>
    <div className="evidence-notice"><LockKeyhole size={18}/><div><strong>Capturing metadata is separate from content capture</strong>
      <p>{health.note} This viewer cannot change capture settings, delete records, or operate the desktop.</p></div></div>
  </div>;
}

type Route = { screen: 'overview' | 'turns' | 'compare' | 'evaluations' | 'api' | 'capture' | 'legacy' } | { screen: 'turn'; id: string };
type Theme = 'auto' | 'light' | 'dark';

function parseHash(hash: string): Route {
  const parts = hash.replace(/^#\/?/, '').split('/');
  if (parts[0] === 'turn' && parts[1]) return { screen: 'turn', id: decodeURIComponent(parts[1]) };
  if (parts[0] === 'turns') return { screen: 'turns' };
  if (parts[0] === 'compare') return { screen: 'compare' };
  if (parts[0] === 'evaluations') return { screen: 'evaluations' };
  if (parts[0] === 'api') return { screen: 'api' };
  if (parts[0] === 'capture') return { screen: 'capture' };
  if (parts[0] === 'legacy') return { screen: 'legacy' };
  return { screen: 'overview' };
}

function applyTheme(theme: Theme): void {
  if (theme === 'auto') delete document.documentElement.dataset.okoTheme;
  else document.documentElement.dataset.okoTheme = theme;
  try { localStorage.setItem('oko-diagnostics-theme', theme); } catch { /* ignore private storage errors */ }
}

function readSavedTheme(): Theme {
  try {
    const saved = localStorage.getItem('oko-diagnostics-theme');
    if (saved === 'auto' || saved === 'light' || saved === 'dark') return saved;
  } catch { /* ignore */ }
  return 'light';
}

function App() {
  const [route, setRoute] = useState<Route>(() => parseHash(window.location.hash));
  const [theme, setTheme] = useState<Theme>(() => readSavedTheme());
  const [hideText, setHideText] = useState(false);
  const [period, setPeriod] = useState<PeriodId>('7d');
  const [source, setSource] = useState<TurnSource>('mine');
  const [turnList, setTurnList] = useState<TurnList | null>(null);
  const [turnsError, setTurnsError] = useState<string | null>(null);
  const [turnsRefreshing, setTurnsRefreshing] = useState(false);
  const [questions, setQuestions] = useState<Record<string, string>>({});
  const [orderedIds, setOrderedIds] = useState<string[]>([]);

  // Legacy overview data, loaded lazily when visiting Evaluations, Capture health, or legacy P3 traces.
  const [overviewData, setOverviewData] = useState<Overview | null>(null);
  const [overviewError, setOverviewError] = useState<string | null>(null);
  const [overviewRefreshing, setOverviewRefreshing] = useState(false);

  useEffect(() => { applyTheme(theme); }, [theme]);

  useEffect(() => {
    const onHash = () => setRoute(parseHash(window.location.hash));
    window.addEventListener('hashchange', onHash);
    return () => window.removeEventListener('hashchange', onHash);
  }, []);

  useEffect(() => {
    const titles: Record<Route['screen'], string> = {
      overview: 'Overview · Oko Diagnostics',
      turns: 'Turns · Oko Diagnostics',
      compare: 'Compare · Oko Diagnostics',
      turn: 'Turn · Oko Diagnostics',
      evaluations: 'Evaluations · Oko Diagnostics',
      api: 'API Explorer · Oko Diagnostics',
      capture: 'Capture Health · Oko Diagnostics',
      legacy: 'P3 Traces · Oko Diagnostics',
    };
    document.title = titles[route.screen];
  }, [route.screen]);

  const navigate = useCallback((hash: string) => {
    if (window.location.hash !== hash) window.location.hash = hash;
    else setRoute(parseHash(hash));
  }, []);

  const refreshTurns = useCallback(async () => {
    setTurnsRefreshing(true);
    try {
      const next = await fetchJson<TurnList>('/api/turns');
      setTurnList(next);
      setTurnsError(null);
    } catch (err) {
      setTurnsError(err instanceof Error ? err.message : 'Unable to load turns');
    } finally {
      setTurnsRefreshing(false);
    }
  }, []);

  const refreshQuestions = useCallback(async (signal?: AbortSignal) => {
    try {
      const next = await fetchJson<{ questions: Record<string, string> }>('/api/turns/text', signal);
      if (!signal?.aborted) setQuestions(next.questions ?? {});
    } catch {
      if (!signal?.aborted) setQuestions({});
    }
  }, []);

  const refreshOverview = useCallback(async () => {
    setOverviewRefreshing(true);
    try {
      const next = await fetchJson<Overview>('/api/overview');
      setOverviewData(next);
      setOverviewError(null);
    } catch (err) {
      setOverviewError(err instanceof Error ? err.message : 'Unable to load diagnostics');
    } finally {
      setOverviewRefreshing(false);
    }
  }, []);

  // Load turns on mount and poll every 3 s while visible on overview/turns/compare/turn routes.
  useEffect(() => { void refreshTurns(); }, [refreshTurns]);
  useEffect(() => {
    if (route.screen !== 'overview' && route.screen !== 'turns' && route.screen !== 'compare' && route.screen !== 'turn') return;
    const timer = window.setInterval(() => {
      if (!document.hidden) void refreshTurns();
    }, 3_000);
    const onVisibility = () => { if (!document.hidden) void refreshTurns(); };
    document.addEventListener('visibilitychange', onVisibility);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisibility);
    };
  }, [route.screen, refreshTurns]);

  // Fetch question previews only when Hide text is off; clear immediately when toggled on.
  useEffect(() => {
    if (hideText) { setQuestions({}); return; }
    const controller = new AbortController();
    void refreshQuestions(controller.signal);
    return () => controller.abort();
  }, [hideText, turnList?.generatedAt, refreshQuestions]);

  // Load legacy overview on demand.
  useEffect(() => {
    if ((route.screen === 'evaluations' || route.screen === 'capture' || route.screen === 'legacy') && !overviewData) {
      void refreshOverview();
    }
  }, [route.screen, overviewData, refreshOverview]);

  const now = turnList ? (Date.parse(turnList.generatedAt) || Date.now()) : Date.now();
  const currentBuild = useMemo(
    () => (turnList ? latestBuild(turnList.turns.filter(t => t.source === source), turnList.writer.buildID) : null),
    [turnList, source],
  );
  const buildSinceMS = currentBuild?.at ?? null;
  const activePeriod: PeriodId = period === 'build' && !currentBuild ? '7d' : period;

  const sourceCounts = useMemo(() => {
    const counts: Record<TurnSource, number> = { mine: 0, benchmark: 0, test: 0 };
    if (!turnList) return counts;
    const filterByPeriod = route.screen !== 'compare';
    for (const t of turnList.turns) {
      if (!filterByPeriod || inPeriod(t.at, activePeriod, now, buildSinceMS)) counts[t.source]++;
    }
    return counts;
  }, [turnList, route.screen, activePeriod, now, buildSinceMS]);

  const fallbackOrder = useMemo(
    () => (turnList?.turns.filter(t => t.source === source).map(t => t.id) ?? []),
    [turnList, source],
  );

  const legacyViewHandler = (v: View) => {
    if (v === 'traces') navigate('#/legacy');
    else navigate(`#/${v}`);
  };

  const runningTurn = useMemo(
    () => (turnList ? findRunningTurn(turnList.turns, source) : null),
    [turnList, source],
  );
  const isTurnsFamily = route.screen === 'overview' || route.screen === 'turns' || route.screen === 'compare' || route.screen === 'turn';

  return <div className="obs-app">
    <header className="obs-top">
      <div className="obs-top__row">
        <a href="#/overview" className="obs-brand" onClick={e => { e.preventDefault(); navigate('#/overview'); }}>
          <span className="obs-brand__eyes" aria-hidden="true"><i /><i /></span>
          Observability
        </a>
        <nav className="obs-tabs" aria-label="Screens">
          <a href="#/overview" className="obs-tab" aria-current={route.screen === 'overview' ? 'page' : undefined}
            onClick={e => { e.preventDefault(); navigate('#/overview'); }}>Overview</a>
          <a href="#/turns" className="obs-tab" aria-current={route.screen === 'turns' || route.screen === 'turn' ? 'page' : undefined}
            onClick={e => { e.preventDefault(); navigate('#/turns'); }}>Turns</a>
          <a href="#/compare" className="obs-tab" aria-current={route.screen === 'compare' ? 'page' : undefined}
            onClick={e => { e.preventDefault(); navigate('#/compare'); }}>Compare</a>
          <span className="obs-tabs__sep" aria-hidden="true" />
          <a href="#/evaluations" className="obs-tab obs-tab--secondary" aria-current={route.screen === 'evaluations' || route.screen === 'legacy' ? 'page' : undefined}
            onClick={e => { e.preventDefault(); navigate('#/evaluations'); }}>Evaluations</a>
          <a href="#/api" className="obs-tab obs-tab--secondary" aria-current={route.screen === 'api' ? 'page' : undefined}
            onClick={e => { e.preventDefault(); navigate('#/api'); }}>API explorer</a>
          <a href="#/capture" className="obs-tab obs-tab--secondary" aria-current={route.screen === 'capture' ? 'page' : undefined}
            onClick={e => { e.preventDefault(); navigate('#/capture'); }}>Capture health</a>
        </nav>
        <div className="obs-top__tools">
          {isTurnsFamily && <>
            <button
              type="button"
              className={`obs-tool${hideText ? ' is-on' : ''}`}
              aria-pressed={hideText}
              title="Hide captured question and answer text, for screen sharing"
              onClick={() => setHideText(v => !v)}
            >
              {hideText ? <EyeOff size={14} aria-hidden="true" /> : <Eye size={14} aria-hidden="true" />}
              {hideText ? 'Text hidden' : 'Hide text'}
            </button>
            <button
              type="button"
              className="obs-tool obs-tool--icon"
              title="Refresh turns"
              aria-label="Refresh turns"
              disabled={turnsRefreshing}
              onClick={() => void refreshTurns()}
            >
              <RefreshCw size={14} className={turnsRefreshing ? 'spin' : ''} aria-hidden="true" />
            </button>
          </>}
          <div className="obs-seg" role="group" aria-label="Theme">
            {(['auto', 'light', 'dark'] as const).map(id => (
              <button key={id} type="button" aria-pressed={theme === id} onClick={() => setTheme(id)}>
                {id[0].toUpperCase() + id.slice(1)}
              </button>
            ))}
          </div>
        </div>
      </div>

      {(route.screen === 'overview' || route.screen === 'turns' || route.screen === 'compare') && (
        <div className="obs-filters">
          {route.screen !== 'compare' && (
            <div className="obs-seg" role="group" aria-label="Period">
              {([
                ['today', 'Today'],
                ['7d', '7 days'],
                ['30d', '30 days'],
                ...(currentBuild ? [['build', `Since build ${currentBuild.label}`] as const] : []),
                ['all', 'All retained'],
              ] as const).map(([id, label]) => (
                <button key={id} type="button" aria-pressed={activePeriod === id} onClick={() => setPeriod(id)}>
                  {label}
                </button>
              ))}
            </div>
          )}
          <div className="obs-seg" role="group" aria-label="Source">
            {([['mine', 'My use'], ['benchmark', 'Benchmark'], ['test', 'Tests']] as const).map(([id, label]) => (
              <button key={id} type="button" aria-pressed={source === id} onClick={() => setSource(id)}>
                {label}<span className="obs-n">{sourceCounts[id]}</span>
              </button>
            ))}
          </div>
          <span className="obs-filters__note">
            {turnList?.oldestAt ? `Journal since ${when(turnList.oldestAt, now)} · ledger up to 90 days · text 24 h` : 'Turn ledger keeps up to 90 days · text kept 24 hours'}
          </span>
        </div>
      )}
    </header>

    {isTurnsFamily ? (
      <main className="obs-main">
        <LiveStrip
          turn={runningTurn}
          question={runningTurn ? (questions[runningTurn.id] ?? null) : null}
          hideText={hideText}
          activeTurnId={route.screen === 'turn' ? route.id : null}
          onOpen={id => navigate(`#/turn/${encodeURIComponent(id)}`)}
        />
        {turnsError && <div className="obs-banner"><CircleAlert size={15} aria-hidden="true" />{turnsError}</div>}
        {!turnList ? (
          <div className="obs-card obs-empty">
            <h2>Oko Observability</h2>
            <p>{turnsError || 'Reading local turn diagnostics…'}</p>
            {turnsError && <button type="button" onClick={() => void refreshTurns()}>Retry</button>}
          </div>
        ) : route.screen === 'turn' ? (
          <TurnPage
            id={route.id}
            list={turnList}
            orderedIds={orderedIds.length ? orderedIds : fallbackOrder}
            hideText={hideText}
            fetchJson={fetchJson}
            onBack={() => navigate('#/turns')}
            onOpen={id => navigate(`#/turn/${encodeURIComponent(id)}`)}
          />
        ) : route.screen === 'compare' ? (
          <ComparePage data={turnList} source={source} />
        ) : route.screen === 'overview' ? (
          <OverviewPage
            data={turnList}
            questions={questions}
            hideText={hideText}
            period={activePeriod}
            source={source}
            buildSinceMS={buildSinceMS}
            onOpen={id => navigate(`#/turn/${encodeURIComponent(id)}`)}
          />
        ) : (
          <TurnsList
            data={turnList}
            questions={questions}
            hideText={hideText}
            period={activePeriod}
            source={source}
            buildSinceMS={buildSinceMS}
            onOpen={id => navigate(`#/turn/${encodeURIComponent(id)}`)}
            onOrderedIds={setOrderedIds}
          />
        )}
      </main>
    ) : (
      <main className="obs-legacy">
        {route.screen === 'api' ? <ApiExplorer />
          : overviewData ? route.screen === 'evaluations' ? <Evaluations data={overviewData} onSelect={legacyViewHandler} />
          : route.screen === 'capture' ? <Capture health={overviewData.health} onRefresh={() => void refreshOverview()} refreshing={overviewRefreshing} />
          : <TraceExplorer data={overviewData} onRefresh={() => void refreshOverview()} refreshing={overviewRefreshing} error={overviewError} />
          : <div className="initial-loading"><span className="initial-mark"><Activity size={26} /></span>
              <h1>Oko Diagnostics</h1><p>{overviewError || 'Reading local evaluation and diagnostic metadata…'}</p>
              {overviewError ? <button className="button button-secondary" onClick={() => void refreshOverview()}><RefreshCw size={15} />Retry</button> : <RefreshCw className="spin" size={20} />}</div>}
      </main>
    )}
  </div>;
}

createRoot(document.getElementById('root')!).render(<StrictMode><App/></StrictMode>);
