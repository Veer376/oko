#!/usr/bin/env node
// Offline, desktop-free signature-to-CUA runtime evaluation. No app activation.
import fs from 'node:fs';
import path from 'node:path';
import { runMatrix, SCENARIOS } from './lib/screen-context-lab.mjs';

const args = process.argv.slice(2);
const index = args.indexOf('--seeds');
const seeds = index >= 0 ? Number(args[index + 1]) : 4;
const fuzzIndex = args.indexOf('--fuzz');
const fuzz = fuzzIndex >= 0 ? Number(args[fuzzIndex + 1]) : 0;
if (
  !Number.isInteger(seeds) ||
  seeds < 1 ||
  seeds > 100 ||
  !Number.isInteger(fuzz) ||
  fuzz < 0 ||
  fuzz > 10000
) {
  console.error('Use --seeds N (1..100), --fuzz M (0..10000)');
  process.exitCode = 2;
} else {
  const report = await runMatrix({ seeds, fuzz });
  const outputIndex = args.indexOf('--report');
  if (outputIndex >= 0) {
    const file = args[outputIndex + 1];
    if (!file || file.startsWith('--')) throw new Error('--report requires an output path');
    fs.mkdirSync(path.dirname(path.resolve(file)), { recursive: true });
    fs.writeFileSync(
      file,
      JSON.stringify(
        {
          ...report,
          generatedAt: new Date().toISOString(),
          scenarios: SCENARIOS.length,
        },
        null,
        2,
      ) + '\n',
      { mode: 0o600 },
    );
  }
  const {
    pass,
    verified_edit,
    safe_refusal,
    wrong_target,
    formatting_loss,
    unknown_after_dispatch,
    unresolved,
    unexpected_effect,
  } = report.counts;
  console.log(
    JSON.stringify(
      {
        mode: report.mode,
        scenarios: SCENARIOS.length,
        fuzz,
        runs: report.runs,
        pass,
        verified_edit,
        safe_refusal,
        wrong_target,
        formatting_loss,
        unknown_after_dispatch,
        unresolved,
        unexpected_effect,
        syntheticLatencyMs: report.syntheticLatencyMs,
        knownGapScenarios: [...new Set(report.knownGaps.map((row) => row.scenario))],
        noUnexpectedRegressions: report.gate.noUnexpectedRegressions,
        safeToRelease:
          report.gate.noUnexpectedRegressions &&
          report.gate.noWrongTargetWrites &&
          report.gate.noDestructiveEffects &&
          report.gate.noUncertainWrites,
      },
      null,
      2,
    ),
  );
  // A known wrong-target test is not a clean release gate, even if the test
  // correctly detects it. Exit 3 instead of disguising the risk as a pass.
  if (
    report.counts.wrong_target ||
    report.counts.formatting_loss ||
    report.counts.unknown_after_dispatch
  )
    process.exitCode = 3;
  else if (report.regressions.length) process.exitCode = 1;
}
