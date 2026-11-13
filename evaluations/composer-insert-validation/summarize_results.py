"""Summarize recorded evidence without inferring unmeasured passes."""
import csv
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path

root = Path(__file__).resolve().parent
records = [json.loads(line) for line in (root / 'results.jsonl').read_text().splitlines()]
assert len({row['id'] for row in records}) == len(records), 'Duplicate attempt IDs'
groups = defaultdict(list)
for row in records:
    variant = row['capture'].get('fixture') or ('gmail' if row.get('surface') == 'gmail' else None)
    surface = row['app'] + (':' + variant if variant else '')
    groups[(surface, row['method'], row['textCase'], row['operation'], row['situation'])].append(row)

cells = []
for key, rows in sorted(groups.items()):
    counts = Counter(row['classification'] for row in rows)
    passing = [row for row in rows if row['classification'] == 'PASS']
    for row in passing:
        assert row['V1']['matchesExpected'] and row['V2']['visuallyReviewed'] and row['V2']['matchesExpected']
        assert row['V3']['matchesExpected'] and not row['sideEffectChanges'] and row['decoy']['unchanged']
    cells.append(dict(zip(['surface', 'method', 'textCase', 'operation', 'situation'], key)) | {
        'attempts': len(rows), 'counts': dict(counts), 'ids': [row['id'] for row in rows],
        'threeOfThree': len(rows) == 3 and counts == {'PASS': 3} and {row['repetition'] for row in rows} == {1, 2, 3},
        'allPass': counts == {'PASS': len(rows)},
        'freshFields': sum('freshField' in row.get('setup', {}) for row in rows),
        'timingMSForPasses': {
            'min': min(row['insertMS'] for row in passing),
            'median': statistics.median(row['insertMS'] for row in passing),
            'max': max(row['insertMS'] for row in passing),
        } if passing else None,
    })

summary = {'recordedAttempts': len(records), 'classifications': dict(Counter(row['classification'] for row in records)), 'cells': cells}
(root / 'summary.json').write_text(json.dumps(summary, indent=2, ensure_ascii=False) + '\n')
with (root / 'attempt-index.csv').open('w', newline='') as stream:
    columns = ['id', 'app', 'surface', 'fixture', 'method', 'operation', 'textCase', 'situation', 'repetition',
               'classification', 'insertMS', 'captureToInsertMS', 'V1', 'V2', 'V3', 'sideEffectChanges',
               'restoreVerifiedByFreshAX', 'commandZRevertedToInsertedValue']
    writer = csv.DictWriter(stream, fieldnames=columns)
    writer.writeheader()
    for row in records:
        item = {key: row.get(key) for key in columns}
        item.update(fixture=row['capture'].get('fixture'), V1=row['V1'].get('matchesExpected'),
                    V2=row['V2'].get('matchesExpected'), V3=row['V3'].get('matchesExpected'),
                    sideEffectChanges=','.join(row['sideEffectChanges']))
        for key in ['restoreVerifiedByFreshAX', 'commandZRevertedToInsertedValue']:
            item[key] = row.get('undo', {}).get(key)
        writer.writerow(item)
print(json.dumps({'attempts': len(records), 'cells': len(cells), 'classifications': summary['classifications']}, sort_keys=True))
