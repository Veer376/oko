/** A one-off report over the journal: turns by kind, gaps by event, bytes by event.
 *
 * It answers three questions before the dashboard is built on top:
 *   - which turns are on disk, and from whom (your use or tests);
 *   - which expected events are missing, and the likeliest cause;
 *   - what fills the 16 MiB journal, and how many days of use it holds.
 *
 * Output is counts, event names and IDs only. It never reads captured text.
 */
import type { Journal } from './journal.ts';
import { launchSource, type Projection } from './turns.ts';
import type { GapCause, TurnKind, TurnOutcome, TurnSource } from '../src/types.ts';

/** Oko's metadata budget (DiagnosticLimits.metadataBytes). */
export const JOURNAL_BUDGET = 16 * 1024 * 1024;
const DAY = 86_400_000;
const KINDS: TurnKind[] = ['answer', 'search', 'command'];
const OUTCOMES: TurnOutcome[] = ['completed', 'cancelled', 'failed', 'unknown', 'running'];
const SOURCES: TurnSource[] = ['mine', 'test'];

/** Event families, by name, for the byte breakdown. First match wins. */
const FAMILIES: [string, RegExp][] = [
  ['Layout and UI state', /^(uiState|notch|slashComposer|conversationLayout|firstCompactAnswer|firstTimelineAnswer)/],
  ['Audio frames, playback and ducking', /^(audioSent|audioDucking|playback)/],
  ['Voice input', /^(shortcut|microphone|transcription|voice|manual|composerCapture)/],
  ['Speech output', /^(speech|synthesis)/],
  ['Agent', /^(harness|turnSummary|run|codex|agent|submission|context|queue|interaction|stop|conversation)/],
  ['Mac actions', /^(open|insertHere|copyToClipboard|composerInsert|computerUse|tool)/],
];

export interface JournalReport {
  generatedAt: string;
  days: number;
  journal: {
    launches: Record<TurnSource | 'empty', number>;
    files: number; bytes: number; malformed: number; skipped: number;
    oldestAt: string | null;
    trimmedLaunches: number;
    gapLaunches: number; lostRecords: number;
    healthLaunch: string | null;
    health: Record<string, number | null>;
  };
  rate: { day: string; mine: number; benchmark: number; test: number }[];
  /** Days the budget holds at the busiest recorded day's rate, counting tests, which share it. */
  daysThatFit: number | null;
  turns: { source: TurnSource; total: number; voice: number; typed: number;
    kinds: Record<TurnKind, number>; outcomes: Record<TurnOutcome, number>; withGaps: number }[];
  unsent: { source: TurnSource; reason: string; count: number }[];
  steers: number;
  gaps: { event: string; cause: GapCause; mine: number; benchmark: number; test: number; examples: string[] }[];
  families: { family: string; count: number; bytes: number }[];
  events: { event: string; count: number; bytes: number }[];
}

const zero = <K extends string>(keys: K[]) => Object.fromEntries(keys.map(key => [key, 0])) as Record<K, number>;

export function buildReport(journal: Journal, projection: Projection, now = Date.now(), days = 7): JournalReport {
  const since = now - days * DAY;
  const inWindow = (at: string | null) => at !== null && Date.parse(at) >= since;
  const sourceOf = new Map(journal.launches.map(launch => [launch.id, launchSource(launch).source]));

  const launches: Record<TurnSource | 'empty', number> = { mine: 0, benchmark: 0, test: 0, empty: 0 };
  for (const launch of journal.launches) {
    const empty = !launch.rows.some(row => {
      const context = row.context as Record<string, unknown> | undefined;
      return typeof context?.interactionID === 'string';
    });
    launches[empty ? 'empty' : sourceOf.get(launch.id)!]++;
  }

  const rateByDay = new Map<string, { mine: number; benchmark: number; test: number }>();
  for (const launch of journal.launches) {
    const source = sourceOf.get(launch.id)!;
    for (const [day, bytes] of launch.dayBytes) {
      if (day === 'unknown' || Date.parse(day) + DAY < since) continue;
      const entry = rateByDay.get(day) ?? { mine: 0, benchmark: 0, test: 0 };
      entry[source] += bytes;
      rateByDay.set(day, entry);
    }
  }
  const rate = [...rateByDay].map(([day, value]) => ({ day, ...value })).sort((a, b) => a.day.localeCompare(b.day));
  const busiest = Math.max(0, ...rate.map(entry => entry.mine + entry.test));

  const turns = projection.turns.filter(turn => inWindow(turn.at));
  const turnRows = SOURCES.map(source => {
    const list = turns.filter(turn => turn.source === source);
    const kinds = zero(KINDS), outcomes = zero(OUTCOMES);
    for (const turn of list) { kinds[turn.kind]++; outcomes[turn.outcome]++; }
    return { source, total: list.length, voice: list.filter(turn => turn.input === 'voice').length,
      typed: list.filter(turn => turn.input === 'typed').length, kinds, outcomes,
      withGaps: list.filter(turn => turn.evidence.missing.length).length };
  });

  const unsentCounts = new Map<string, { source: TurnSource; reason: string; count: number }>();
  for (const item of projection.unsent.filter(item => inWindow(item.at))) {
    const key = `${item.source} ${item.reason}`;
    const entry = unsentCounts.get(key) ?? { source: item.source, reason: item.reason, count: 0 };
    entry.count++;
    unsentCounts.set(key, entry);
  }

  const gapCounts = new Map<string, JournalReport['gaps'][number]>();
  for (const turn of turns) {
    for (const gap of turn.evidence.missing) {
      const key = `${gap.event} ${gap.cause}`;
      const entry = gapCounts.get(key) ?? { event: gap.event, cause: gap.cause, mine: 0, benchmark: 0, test: 0, examples: [] };
      entry[turn.source]++;
      if (turn.source === 'mine' && entry.examples.length < 3) entry.examples.push(turn.id);
      gapCounts.set(key, entry);
    }
  }

  const events = [...journal.eventBytes].map(([event, tally]) => ({ event, ...tally }))
    .sort((a, b) => b.bytes - a.bytes);
  const families = new Map<string, { family: string; count: number; bytes: number }>();
  for (const entry of events) {
    const family = FAMILIES.find(([, pattern]) => pattern.test(entry.event))?.[0] ?? 'Other';
    const total = families.get(family) ?? { family, count: 0, bytes: 0 };
    total.count += entry.count; total.bytes += entry.bytes;
    families.set(family, total);
  }

  return {
    generatedAt: new Date(now).toISOString(), days,
    journal: {
      launches, files: journal.files, bytes: journal.bytes, malformed: journal.malformed, skipped: journal.skipped,
      oldestAt: journal.launches.map(launch => launch.firstAt).filter((at): at is string => !!at).sort()[0] ?? null,
      trimmedLaunches: journal.launches.filter(launch => launch.removedBefore !== null).length,
      gapLaunches: journal.launches.filter(launch => launch.gaps.length).length,
      lostRecords: journal.launches.reduce((sum, launch) =>
        sum + launch.gaps.reduce((lost, gap) => lost + gap.before - gap.after - 1, 0), 0),
      healthLaunch: journal.status.launchID, health: journal.status.health,
    },
    rate, daysThatFit: busiest > 0 ? JOURNAL_BUDGET / busiest : null,
    turns: turnRows,
    unsent: [...unsentCounts.values()].sort((a, b) => b.count - a.count),
    steers: turns.reduce((sum, turn) => sum + turn.steers.length, 0),
    gaps: [...gapCounts.values()].sort((a, b) => (b.mine - a.mine) || (b.test - a.test)),
    families: [...families.values()].sort((a, b) => b.bytes - a.bytes),
    events,
  };
}

const CAUSE: Record<GapCause, string> = {
  notRecorded: 'not recorded on this path', dropped: 'dropped while writing',
  retention: 'removed by retention', quit: 'Oko quit mid-turn',
};
const SOURCE: Record<TurnSource, string> = { mine: 'Your use', benchmark: 'Benchmark', test: 'Tests' };
const mib = (bytes: number) => `${(bytes / 1024 / 1024).toFixed(1)} MiB`;
const kb = (bytes: number) => bytes >= 1024 * 1024 ? mib(bytes) : `${Math.round(bytes / 1024)} KB`;
const share = (part: number, whole: number) => whole ? `${Math.round(part / whole * 100)}%` : '—';
const table = (head: string[], rows: (string | number)[][]) => [
  `| ${head.join(' | ')} |`, `| ${head.map((_, i) => i ? '---:' : '---').join(' | ')} |`,
  ...rows.map(row => `| ${row.join(' | ')} |`),
].join('\n');

/** Markdown for a terminal or a doc. */
export function formatReport(report: JournalReport): string {
  const j = report.journal;
  const health = Object.entries(j.health).map(([key, value]) => `${key} ${value ?? '—'}`).join(', ');
  const out: string[] = [
    `# Oko journal report`, '',
    `${report.generatedAt.slice(0, 16).replace('T', ' ')} UTC · turns from the last ${report.days} days · bytes from the whole retained journal.`, '',
    '## Journal', '',
    `- **Launches:** ${j.launches.mine} your use, ${j.launches.test} tests, ${j.launches.empty} with no interaction.`,
    `- **Size:** ${mib(j.bytes)} of the ${mib(JOURNAL_BUDGET)} budget, in ${j.files} files. Oldest record ${j.oldestAt ?? 'unknown'}.`,
    `- **Holes:** ${j.trimmedLaunches} launches lost their start to retention; ${j.gapLaunches} launches skipped sequence numbers (${j.lostRecords} records). ${j.malformed} malformed lines${j.skipped ? `, ${j.skipped} files skipped over the reader's budget` : ''}.`,
    `- **Writer health** (launch ${j.healthLaunch?.slice(0, 8) ?? 'unknown'} only; earlier launches' counters are not kept): ${health || 'unavailable'}.`,
    '',
    '### Bytes per day', '',
    table(['Day (UTC)', 'Your use', 'Tests', 'Total'],
      report.rate.map(entry => [entry.day, kb(entry.mine), kb(entry.test), kb(entry.mine + entry.test)])),
    '',
    report.daysThatFit === null ? 'No dated records.' :
      `At the busiest day's rate, the budget holds **${report.daysThatFit.toFixed(1)} days**. Tests write into the same journal and count against it.`,
    '', '## Turns', '',
    table(['Source', 'Turns', 'Voice', 'Typed', ...KINDS, ...OUTCOMES, 'With gaps'],
      report.turns.map(row => [SOURCE[row.source], row.total, row.voice, row.typed,
        ...KINDS.map(kind => row.kinds[kind]), ...OUTCOMES.map(outcome => row.outcomes[outcome]), row.withGaps])),
    '',
    `Questions sent as steering to a running turn: ${report.steers}. Whether each reached the model is not recorded yet.`, '',
    `Interactions that never reached the agent: ${report.unsent.length ? report.unsent.map(item =>
      `${SOURCE[item.source].toLowerCase()} ${item.count} × ${item.reason}`).join('; ') : 'none'}.`,
    '', '## Missing events', '',
    report.gaps.length ? table(['Event', 'Likely cause', 'Your turns', 'Test turns', 'Examples (your turns)'],
      report.gaps.map(gap => [`\`${gap.event}\``, CAUSE[gap.cause], gap.mine, gap.test,
        gap.examples.map(id => `\`${id.slice(0, 8)}\``).join(' ')])) : 'None: every turn has the events its kind should have.',
    '', '## What fills the journal', '',
    table(['Family', 'Records', 'Bytes', 'Share'],
      report.families.map(f => [f.family, f.count, kb(f.bytes), share(f.bytes, j.bytes)])),
    '',
    table(['Event', 'Records', 'Bytes', 'Share'],
      report.events.slice(0, 15).map(e => [`\`${e.event}\``, e.count, kb(e.bytes), share(e.bytes, j.bytes)])),
    '',
  ];
  return out.join('\n');
}
