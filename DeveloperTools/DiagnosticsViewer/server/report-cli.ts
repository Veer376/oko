/** `npm run report [days]`: print the journal report for this Mac. Read-only, counts only. */
import { defaultPaths } from './data.ts';
import { readJournal } from './journal.ts';
import { buildReport, formatReport } from './report.ts';
import { projectTurns } from './turns.ts';

const days = Number(process.argv[2] ?? 7);
if (!Number.isInteger(days) || days < 1 || days > 90) throw new Error('days must be an integer from 1 to 90');
const journal = await readJournal(defaultPaths().app);
process.stdout.write(formatReport(buildReport(journal, projectTurns(journal), Date.now(), days)));
