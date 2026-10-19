#!/usr/bin/env node
// Historical header-only cohort producer is retained under research/historical.
process.stderr.write("This producer is retired: use scripts/native-observation-comparison.mjs, which retains full image/AX artifacts and per-observation oracle brackets.\n");
process.exitCode=2;
