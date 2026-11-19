# Main integration — 30 October 2026

Merged the UI branch into main, retaining main's follow-up delivery, caret-aware commands, paste handling and speech verbalization changes. The single merge conflict was the composer focus callback: the requested neutral border wins while caret selection remains intact.

Verification on merged main: deterministic design tokens check passed; MVCIsland package executed 50 tests, zero failures, one opt-in capture skip; automated integration passed 616 app tests and 14 Python tests. The first integration attempt stopped before compilation because the default dependency cache had missing checkouts; rerunning with a complete existing dependency cache passed. Tests regenerated historical fixture paths; original retained evidence was restored, with extra generated images moved to temporary storage.

Main's unfinished browser/settings changes were temporarily stashed for isolation and restored after the merge. Development continues in `/Users/aryaveer/Projects/mac-voice-companion`. This integration does not replace the installed application.
