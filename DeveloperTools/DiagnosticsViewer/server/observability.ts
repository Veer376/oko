import type { InteractionObservability } from '../src/types.ts';

type Row = Record<string, unknown>;
const obj = (value: unknown): Row => value !== null && typeof value === 'object' && !Array.isArray(value) ? value as Row : {};
const str = (value: unknown): string | null => typeof value === 'string' ? value : null;
const timestamp = (row: Row | undefined): number | null => {
  const raw = str(row?.timestamp);
  if (!raw) return null;
  const ms = Date.parse(raw);
  return Number.isFinite(ms) ? ms : null;
};
const duration = (start: number | null, end: number | null): number | null =>
  start !== null && end !== null && end >= start && end - start <= 24 * 60 * 60_000 ? end - start : null;
const utc = (ms: number | null): string | null => ms === null ? null : new Date(ms).toISOString();

/** Timings come from one Companion process clock. No cross-process summation. */
export function observeInteraction(source: readonly unknown[]): InteractionObservability {
  const rows = source.map(obj).filter(row => typeof row.event === 'string').sort((a,b) => {
    const ai = typeof a.sequence === 'number' ? a.sequence : 0;
    const bi = typeof b.sequence === 'number' ? b.sequence : 0;
    return ai - bi;
  });
  // Every v2 Companion journal record carries process-local monotonic elapsed
  // time. Use it when complete; never mix it with wall-clock timestamps.
  const monotonic = rows.length > 0 && rows.every(row =>
    typeof row.elapsedMilliseconds === 'number' && Number.isFinite(row.elapsedMilliseconds));
  const clockTime = (row: Row | undefined): number | null => row && monotonic
    ? row.elapsedMilliseconds as number : timestamp(row);
  const between = (startRow: Row | undefined, endRow: Row | undefined): number | null =>
    duration(clockTime(startRow),clockTime(endRow));
  const find = (...names: string[]) => rows.find(row => names.includes(str(row.event) || ''));
  const last = (...names: string[]) => [...rows].reverse().find(row => names.includes(str(row.event) || ''));

  const shortcutRow = find('shortcutPressed'), submissionRow = find('submissionAccepted');
  const startRow = find('interactionStarted') ?? shortcutRow ?? submissionRow;
  const ackRow = find('turnAcknowledged');
  const terminalRow = last('interactionCompleted') ?? last('runCompleted', 'runFailed');
  const shortcut = clockTime(shortcutRow);
  const submission = clockTime(submissionRow);
  const ack = clockTime(ackRow);
  const signalTimes = rows.filter(row =>
    ['firstReasoningEvent','codexFirstToken','firstToolActivity','firstAnswerReceived'].includes(str(row.event) || ''))
    .map(row => {
      const preserved = obj(row.details).observedElapsedMS;
      return monotonic && typeof preserved === 'number' && Number.isFinite(preserved)
        ? preserved : clockTime(row);
    }).filter((value): value is number => value !== null);
  const firstSignal = signalTimes.length ? Math.min(...signalTimes) : null;
  const terminal = clockTime(terminalRow);
  const agentWindowMs = duration(ack, terminal);

  const grouped = new Map<string, Row[]>();
  for (const row of rows) {
    const id = str(obj(row.context).toolCallID);
    if (!id || !/^[0-9a-f]{8}-[0-9a-f-]{27,}$/i.test(id)) continue;
    const events = grouped.get(id) || [];
    events.push(row);
    grouped.set(id, events);
  }

  const intervals: [number,number][] = [];
  let incompleteIntervals = false;
  const tools: InteractionObservability['tools'] = [...grouped].map(([id, events]) => {
    const opening = events.find(row => ['toolReceived', 'toolAdmitted', 'computerUseToolStarted'].includes(str(row.event) || ''));
    const closing = [...events].reverse().find(row => ['toolCompleted', 'toolFailed', 'computerUseToolCompleted', 'computerUseToolFailed'].includes(str(row.event) || ''));
    let start = clockTime(opening);
    const end = clockTime(closing);
    const measured = obj(closing?.details).durationMS;
    const monotonicMs = typeof measured === 'number' && Number.isFinite(measured) && measured >= 0 && measured < 24 * 60 * 60_000
      ? measured : null;
    // The outer call includes admission/queue/bridge waiting; durationMS is
    // inner tool execution. Do not mix the two in the wall-time allocation.
    const elapsed = duration(start, end);
    if (start !== null && end !== null && ack !== null && terminal !== null) {
      const lo = Math.max(ack,start), hi = Math.min(terminal,end);
      if (hi >= lo) intervals.push([lo,hi]);
    } else if (opening || closing) incompleteIntervals = true;
    const outcome = !closing ? 'pending' : ['toolFailed','computerUseToolFailed'].includes(str(closing.event) || '') ? 'failed' : 'completed';
    return { id, startedAt: timestamp(opening) !== null ? utc(timestamp(opening)) : null,
      endedAt: timestamp(closing) !== null ? utc(timestamp(closing)) : null,
      durationMs: elapsed, executionMs: monotonicMs, outcome };
  });
  intervals.sort((a,b) => a[0]-b[0]);
  let toolWallMs: number | null = null;
  if (agentWindowMs !== null && !incompleteIntervals) {
    toolWallMs = 0;
    let end = -Infinity;
    for (const [start, stop] of intervals) {
      toolWallMs += Math.max(0, stop - Math.max(start,end));
      end = Math.max(end,stop);
    }
    toolWallMs = Math.min(agentWindowMs,toolWallMs);
  }
  const inputOrigin = shortcut !== null ? 'shortcut' : submission !== null ? 'submission' : 'unavailable';
  return {
    totalMs: between(startRow,terminalRow),
    inputToAckMs: duration(shortcut ?? submission,ack), inputOrigin,
    releaseToSubmissionMs: between(find('shortcutReleased'),submissionRow),
    acknowledgeToFirstSignalMs: duration(ack,firstSignal), agentWindowMs,
    toolWallMs,
    unclassifiedAgentMs: toolWallMs !== null && agentWindowMs !== null ? agentWindowMs - toolWallMs : null,
    tools,
    note: 'App-clock observations, not a causal diagnosis. Tool wall time includes admission and bridge waits; individual execution spans are measured separately. Time outside tools includes model processing, writing and other waiting, not verified idle or thinking time.',
  };
}
