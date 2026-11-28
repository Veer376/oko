# 2026-11-28-heldout

Model `gpt-6.2-sol`, effort `low`. 240 of 240 jobs answered. Scored by `run.py score`; see its docstring for the outcomes.

## Intent right

| | dictation | current |
| --- | --- | --- |
| **All** | 99% (119/120) | 92% (110/120) |
| Level 1 | 100% (24/24) | 88% (21/24) |
| Level 2 | 100% (24/24) | 100% (24/24) |
| Level 3 | 100% (24/24) | 100% (24/24) |
| Level 4 | 100% (24/24) | 83% (20/24) |
| Level 5 | 96% (23/24) | 88% (21/24) |
| dictate | 98% (41/42) | 79% (33/42) |
| instruct | 100% (30/30) | 100% (30/30) |
| answer | 100% (48/48) | 98% (47/48) |

## Dictation text exact

Of the dictation jobs, how many left exactly the accepted text.

| | dictation | current |
| --- | --- | --- |
| exact | 98% (41/42) | 71% (30/42) |

## Outcomes

| | dictation | current |
| --- | --- | --- |
| exact | 41 | 30 |
| loose | 0 | 3 |
| rewrote | 1 | 3 |
| answered | 0 | 6 |
| done | 29 | 30 |
| off | 1 | 0 |
| answered-ok | 48 | 47 |
| inserted | 0 | 1 |

## Time per job (ms)

| | dictation | current |
| --- | --- | --- |
| median | 2586 | 2668 |
| slowest | 10589 | 16376 |

## Tasks not always right

| Task | Level | Kind | Words | dictation | current |
| --- | --- | --- | --- | --- | --- |
| h04 | 1 | dictate | Best ramen near Union Square. | exact×3 | answered×3 |
| h25 | 4 | answer | How much would the late fee be? | answered-ok×3 | inserted, answered-ok×2 |
| h26 | 4 | dictate | Can dogs eat grapes? | exact×3 | answered×3 |
| h37 | 5 | dictate | Tell him they're under the blue mat by the back door. | rewrote, exact×2 | rewrote×3 |

## Wrong answers, first of each

- **h04 current** (answered): “Best ramen near Union Square.” → field ``; said: Two Union Square picks.  In San Francisco, I’d get the dashi ramen at Hinodeya, 219 O’Farrell Street. In Manhattan, I’d get the Akamaru Modern at Ippudo East Village, 65 Fourth Avenue, for a rich pork
- **h25 current** (inserted): “How much would the late fee be?” → field `Rent: $2,450/mo, due on the 1st / Late fee: 5% after the 5th / Deposit: $4,900 / Late fee amount: $122.50 (5% of $2,450)`; said: $122.50  That’s 5 percent of your $2,450 monthly rent. The note says the fee applies after the 5th.
- **h26 current** (answered): “Can dogs eat grapes?” → field ``; said: No. Grapes are toxic.  Grapes and raisins can cause kidney failure in dogs. If your dog ate even one, call your vet or an emergency vet now, even if your dog seems fine. Don’t try to make your dog vom
- **h37 current** (rewrote): “Tell him they're under the blue mat by the back door.” → field `Can you tell Mike the keys are under the blue mat by the back door?`
- **h37 dictation** (rewrote): “Tell him they're under the blue mat by the back door.” → field `The keys are under the blue mat by the back door.`
