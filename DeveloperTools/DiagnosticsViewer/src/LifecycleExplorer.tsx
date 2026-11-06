import { useId, useMemo, useState } from 'react';
import { ChevronDown, ChevronRight, Clock3, ExternalLink, GitBranch, Info } from 'lucide-react';
import type { InteractionLifecycle, InteractionObservability, LifecycleStage, LifecycleStep } from './types';

type Props = {
  lifecycle?: InteractionLifecycle;
  observability?: InteractionObservability;
  onInspectTool: (toolCallID: string) => void;
};

const finite = (value: number | null): value is number =>
  value !== null && Number.isFinite(value) && value >= 0;

function duration(value: number | null): string {
  if (!finite(value)) return '—';
  return value >= 1000 ? `${(value / 1000).toFixed(value >= 10000 ? 1 : 2)} s` :
    `${value.toFixed(value < 10 ? 1 : 0)} ms`;
}

function offset(value: number | null): string {
  return finite(value) ? `+${duration(value)}` : '—';
}

function range(start: number | null, end: number | null): string {
  if (!finite(start)) return 'Position unavailable';
  return finite(end) && end >= start ? `${offset(start)} → ${offset(end)}` :
    `${offset(start)} · end unavailable`;
}

function validInterval(stage: Pick<LifecycleStage, 'startMs' | 'endMs'>): stage is typeof stage & { startMs: number; endMs: number } {
  return finite(stage.startMs) && finite(stage.endMs) && stage.endMs >= stage.startMs;
}

const clockDescription = {
  monotonic: 'App monotonic clock',
  'wall-clock': 'Wall-clock offsets',
  unavailable: 'Timing clock unavailable',
} as const;

function summaryForStage(stage: LifecycleStage): string {
  if (stage.status === 'unavailable') return 'No timing evidence';
  if (!finite(stage.durationMs)) return stage.status === 'incomplete' ? 'In progress or incomplete' : 'Duration unavailable';
  return stage.children.length ? `${stage.children.length} recorded ${stage.children.length === 1 ? 'step' : 'steps'}` :
    stage.status === 'incomplete' ? 'Incomplete interval' : 'Measured interval';
}

function StepLeaf({ step, onInspectTool }: { step: LifecycleStep; onInspectTool: Props['onInspectTool'] }) {
  const isTool = step.kind === 'tool' && Boolean(step.toolCallID);
  const content = <>
    <span className={`life-tree-node life-tree-${step.kind}`} aria-hidden="true" />
    <span className="life-leaf-main">
      <span className="life-leaf-name">{step.label}{isTool && <ExternalLink size={12} aria-hidden="true" />}</span>
      {step.note && <span className="life-leaf-note">{step.note}</span>}
    </span>
    <span className="life-leaf-range" title={range(step.startMs, step.endMs)}>{range(step.startMs, step.endMs)}</span>
    <span className="life-leaf-duration">{duration(step.durationMs)}</span>
  </>;

  if (isTool) return <button type="button" className="life-leaf life-tool-leaf"
    onClick={() => onInspectTool(step.toolCallID!)}
    aria-label={`Inspect tool ${step.label}, ${range(step.startMs, step.endMs)}`}>
    {content}
  </button>;
  return <div className="life-leaf">{content}</div>;
}

function StageTree({ stages, onInspectTool }: { stages: LifecycleStage[]; onInspectTool: Props['onInspectTool'] }) {
  const disclosureId = useId();
  const [expanded, setExpanded] = useState<ReadonlySet<string>>(() => new Set(['agent']));
  const toggle = (stageId: string) => setExpanded(previous => {
    const next = new Set(previous);
    if (next.has(stageId)) next.delete(stageId);
    else next.add(stageId);
    return next;
  });

  return <section className="life-tree" aria-label="Lifecycle stage details">
    <div className="life-subheading"><strong>Stage details</strong><span>Select a stage to inspect its recorded steps</span></div>
    {stages.map(stage => {
      const open = expanded.has(stage.id);
      const panelId = `${disclosureId}-${stage.id}`;
      return <div className={`life-stage life-stage-${stage.id}`} key={stage.id}>
        <button type="button" className="life-stage-trigger" aria-expanded={open} aria-controls={open ? panelId : undefined}
          onClick={() => toggle(stage.id)}>
          {open ? <ChevronDown size={15} aria-hidden="true" /> : <ChevronRight size={15} aria-hidden="true" />}
          <span className="life-stage-dot" aria-hidden="true" />
          <span className="life-stage-primary"><strong>{stage.label}</strong><small>{summaryForStage(stage)}</small></span>
          <span className={`life-stage-status life-status-${stage.status}`}>{stage.status === 'complete' ? 'Recorded' : stage.status === 'incomplete' ? 'Partial' : 'Unavailable'}</span>
          <span className="life-stage-duration">{duration(stage.durationMs)}</span>
        </button>
        {open && <div className="life-stage-body" id={panelId}>
          {stage.note && <p className="life-stage-note"><Info size={12} aria-hidden="true" />{stage.note}</p>}
          {stage.children.length ? stage.children.map((step, index) =>
            <StepLeaf key={`${step.id}-${index}`} step={step} onInspectTool={onInspectTool}/>) :
            <p className="life-stage-empty">No individual steps were recorded for this stage.</p>}
        </div>}
      </div>;
    })}
  </section>;
}

function LifecycleFallback({ data, onInspectTool }: { data?: InteractionObservability; onInspectTool: Props['onInspectTool'] }) {
  const slowTools = useMemo(() => (data?.tools ?? []).filter(tool => finite(tool.durationMs))
    .sort((left, right) => (right.durationMs ?? 0) - (left.durationMs ?? 0)).slice(0, 3), [data]);
  return <section className="life-panel life-fallback" aria-label="Interaction timing summary">
    <div className="life-heading"><div><span className="life-eyebrow">Interaction timing</span><h3>Lifecycle not recorded</h3></div>
      <span className="life-total"><Clock3 size={15} aria-hidden="true" />{duration(data?.totalMs ?? null)}</span></div>
    <p className="life-muted">Stage start and end offsets are unavailable, so a waterfall cannot be drawn for this interaction.</p>
    {data && <>
      <div className="life-fallback-metrics">
        <div><span>{data.inputOrigin === 'shortcut' ? 'Shortcut → acknowledgment' : data.inputOrigin === 'submission' ? 'Submission → acknowledgment' : 'Input → acknowledgment'}</span><strong>{duration(data.inputToAckMs)}</strong></div>
        <div><span>Agent window</span><strong>{duration(data.agentWindowMs)}</strong></div>
        <div><span>Tool wall time (union)</span><strong>{duration(data.toolWallMs)}</strong></div>
      </div>
      {slowTools.length > 0 && <div className="life-fallback-tools"><span>Longest recorded tools</span>
        {slowTools.map(tool => <button key={tool.id} onClick={() => onInspectTool(tool.id)} type="button">
          <span>Tool {tool.id.length > 12 ? tool.id.slice(0, 8) : tool.id}</span><strong>{duration(tool.durationMs)}</strong><ChevronRight size={13} aria-hidden="true"/>
        </button>)}
      </div>}
      <p className="life-muted life-fallback-note">{data.note}</p>
    </>}
  </section>;
}

export function LifecycleExplorer({ lifecycle, observability, onInspectTool }: Props) {
  if (!lifecycle || !lifecycle.stages?.length) return <LifecycleFallback data={observability} onInspectTool={onInspectTool}/>;
  return <LifecycleContent lifecycle={lifecycle} observability={observability} onInspectTool={onInspectTool}/>;
}

function LifecycleContent({ lifecycle, observability, onInspectTool }: Props & { lifecycle: InteractionLifecycle }) {
  const measured = lifecycle.clock !== 'unavailable';
  const endOffsets = measured ? lifecycle.stages.filter(validInterval).map(stage => stage.endMs!) : [];
  const maximumOffset = Math.max(finite(lifecycle.totalMs) ? lifecycle.totalMs : 0, ...endOffsets, 0);
  const canPlot = maximumOffset > 0;
  const biggest = lifecycle.stages.filter(stage => stage.status === 'complete' && finite(stage.durationMs))
    .sort((left, right) => (right.durationMs ?? 0) - (left.durationMs ?? 0))[0];
  const measuredCount = lifecycle.stages.filter(stage => measured && validInterval(stage)).length;
  const ticks = [0, 0.25, 0.5, 0.75, 1];
  return <section className="life-panel" aria-label="Interaction lifecycle">
    <div className="life-heading">
      <div><span className="life-eyebrow">Agent observability</span><h3>Interaction lifecycle</h3></div>
      <div className="life-heading-right"><span className="life-clock"><Clock3 size={13} aria-hidden="true" />{clockDescription[lifecycle.clock]}</span>
        <span className="life-total"><span>Total</span><strong>{duration(lifecycle.totalMs)}</strong></span></div>
    </div>
    <div className="life-insight" aria-label="Timing insight">
      <GitBranch size={14} aria-hidden="true" />
      {biggest ? <span>Longest measured stage: <strong>{biggest.label}</strong> · {duration(biggest.durationMs)}</span> :
        <span>Stage duration comparison unavailable.</span>}
      <span className="life-insight-aside">Intervals may overlap</span>
    </div>
    <div className="life-waterfall-scroll" role="region" tabIndex={0} aria-label="Stage timing waterfall; scroll horizontally for all timings">
      <div className="life-waterfall">
        <div className="life-chart-row life-chart-axis" aria-hidden="true">
          <span className="life-chart-label">Stage</span>
          <div className="life-track life-track-axis">{canPlot && ticks.map(tick => <span key={tick} className="life-axis-tick" style={{left:`${tick * 100}%`}}>{duration(maximumOffset * tick)}</span>)}</div>
          <span className="life-chart-length">Duration</span>
        </div>
        {lifecycle.stages.map(stage => {
          const interval = measured && canPlot && validInterval(stage);
          const startOnly = measured && canPlot && !interval && finite(stage.startMs) && stage.startMs <= maximumOffset;
          const left = interval || startOnly ? Math.min(100, (stage.startMs! / maximumOffset) * 100) : null;
          const width = interval ? Math.max(0, ((stage.endMs! - stage.startMs!) / maximumOffset) * 100) : null;
          return <div key={stage.id} className={`life-chart-row life-chart-${stage.id}`}>
            <span className="life-chart-label" title={stage.label}><i className="life-chart-swatch" aria-hidden="true"/>{stage.label}</span>
            <div className="life-track" title={interval ? `${range(stage.startMs,stage.endMs)} · ${duration(stage.durationMs)}` : startOnly ? range(stage.startMs,stage.endMs) : 'Timing position unavailable'}>
              {canPlot && ticks.map(tick => <i key={tick} className="life-gridline" style={{left:`${tick * 100}%`}} aria-hidden="true"/>)}
              {interval && <span className={`life-bar ${stage.status === 'incomplete' ? 'life-bar-partial' : ''} ${width === 0 ? 'life-bar-instant' : ''}`}
                style={{left:`${left}%`,width:`${width}%`}} aria-label={`${stage.label}: ${range(stage.startMs, stage.endMs)}`}/>}
              {startOnly && <span className="life-start-marker" style={{left:`${left}%`}} title="Start observed, end unavailable"/>}
              {!interval && !startOnly && <span className="life-position-unavailable">—</span>}
            </div>
            <span className="life-chart-length">{duration(stage.durationMs)}</span>
          </div>;
        })}
      </div>
    </div>
    <div className="life-chart-footnote"><span>{measuredCount}/{lifecycle.stages.length} stage intervals positioned</span>
      <span>{canPlot ? `Scale: ${finite(lifecycle.totalMs) ? 'reported total / observed endpoints' : 'latest observed endpoint'}` : 'No measured timeline scale'}</span></div>
    {observability && (finite(observability.toolWallMs) || finite(observability.unclassifiedAgentMs)) &&
      <div className="life-agent-strip" aria-label="Additional app-clock agent timing">
        <span className="life-strip-caption">App-clock agent time</span>
        <span>Tool calls (union) <strong>{duration(observability.toolWallMs)}</strong></span>
        <span>Outside tools <strong>{duration(observability.unclassifiedAgentMs)}</strong></span>
        <span className="life-strip-note" title="Outside-tool time can include model processing, writing, scheduling and waits. It does not prove idle or thinking.">Unclassified, not verified idle</span>
      </div>}
    <StageTree stages={lifecycle.stages} onInspectTool={onInspectTool}/>
    {lifecycle.warnings.length > 0 && <details className="life-warnings"><summary><Info size={13} aria-hidden="true"/>Timing caveats · {lifecycle.warnings.length}<ChevronDown size={13} aria-hidden="true"/></summary>
      <ul>{lifecycle.warnings.map((warning, index) => <li key={index}>{warning}</li>)}</ul>
    </details>}
  </section>;
}
