import type { HarnessRun } from '../server/harness';
import { socketTimingLines } from './turns/model';

export function HarnessRunDetails({ run }: { run: HarnessRun }) {
  const summary = run.summary;
  const answer = {text: 'text', blocks: 'action block', textAndBlocks: 'text and action block'};
  const result = summary?.answer && answer[summary.answer as keyof typeof answer];
  return <section className="harness-run" aria-label="Harness execution">
    <h4>Oko harness <small>{[summary?.model, summary?.effort].filter(Boolean).join(' · ')}</small></h4>
    <p>{summary?.outcome ?? 'Turn outcome unavailable'}{summary?.outcome !== 'completed' && summary?.stage && ' during ' + summary.stage}
      {result && ' · returned ' + result}{summary?.firstAnswerMs != null && ' · first answer at ' + summary.firstAnswerMs + ' ms'}
      {summary?.durationMs != null && ' · total ' + summary.durationMs + ' ms'}{summary?.failure && ' · ' + summary.failure}
      {summary?.networkCode != null && ' · network error ' + summary.networkCode}
      {summary?.httpStatus != null && ' · HTTP ' + summary.httpStatus}</p>
    {summary?.images != null && <p>New input · {summary.imageCount ?? '—'} images · {summary.skills ?? '—'} skills
      {summary.unavailableScenes != null && summary.unavailableScenes > 0 && ' · ' + summary.unavailableScenes + ' unavailable scenes'}
      {summary.images.map((img, i) => <span key={i}> · {img.source ?? 'image'} {img.width && img.height ?
        img.width + ' × ' + img.height : '(size unavailable)'}{img.detail && ' (' + img.detail + ')'}</span>)}
      {summary.imageCount != null && summary.imageCount > summary.images.length && ' · further dimensions omitted'}</p>}
    {run.calls.length > 0 && <details className="harness-calls"><summary>{run.calls.length} recorded model {run.calls.length === 1 ? 'request' : 'requests'}</summary>
      <table aria-label="Model requests">
      <thead><tr>{['Call', 'Route', 'Start in turn', 'Duration', 'Input', 'Model activity'].map(name => <th key={name} scope="col">{name}</th>)}</tr></thead>
      <tbody>{run.calls.map((call, i) => <tr key={i}>
        <td>{call.index ?? '—'} · {call.outcome ?? 'unknown'}</td>
        <td>{call.transport ?? '—'}{call.reused != null && (call.reused ? ' · reused' : ' · new')}
          {call.waitMs != null && ' · waited ' + call.waitMs + ' ms'}
          {call.fallback && ' · ' + call.fallback}{call.fallbackCode != null && ' (' + call.fallbackCode + ')'}</td>
        <td>{call.startMs == null ? '—' : call.startMs + ' ms'}</td>
        <td>{call.durationMs == null ? '—' : call.durationMs + ' ms'}
          {call.socketTiming?.createdMS == null && call.createdMs != null && <small>Response started at {call.createdMs} ms</small>}
          {socketTimingLines(call.socketTiming).map(line => <small key={line}>{line}</small>)}
          {call.firstTextMs != null && <small>First text at {call.firstTextMs} ms</small>}</td>
        <td>{call.images ?? '—'} images · {call.toolResults ?? '—'} tool results · {call.inputTokens ?? '—'} tokens</td>
        <td>{call.functionCalls ?? '—'} function calls
          {!!call.unsupportedFunctions && ' (' + call.unsupportedFunctions + ' unsupported)'} · {call.webSearches ?? '—'} web searches</td>
      </tr>)}</tbody></table></details>}
  </section>;
}
