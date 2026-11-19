#!/usr/bin/env bash
# Source-only P0-P4 regression gate. This never starts a signed-GUI fixture.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

# Catch silent test loss from moving test files or breaking discovery.
python3 -B - <<'PY'
import sys
import unittest

groups = {
    'test_reliability_*.py': 29,
    'test_computer_use_timeline.py': 11,
    'test_p3_*.py': 23,
    'test_wrapper_release_gate.py': 7,
}
for pattern, minimum in groups.items():
    suite = unittest.TestLoader().discover('Tests', pattern=pattern)
    found = suite.countTestCases()
    if found < minimum:
        raise SystemExit(f'{pattern}: discovered {found} tests; expected at least {minimum}')
    print(f'\n[{pattern}] {found} discovered tests', flush=True)
    result = unittest.TextTestRunner(verbosity=1).run(suite)
    if not result.wasSuccessful():
        sys.exit(1)
PY

(cd ComputerUse && npm run check)
(cd DeveloperTools/DiagnosticsViewer && npm run check)

printf '\nP0-P4 source regression gate passed. Signed GUI and broad Swift suites are separate gates.\n'
