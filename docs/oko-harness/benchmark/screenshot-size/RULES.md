# Rules and questions

How the [screenshot size benchmark](README.md) decides. The rules and predictions were committed before the first run, on 22 December 2026; every later change is listed with its reason.

## Rules

**Good enough** means, on the 144 questions kept back, for reading and for pointing separately:

1. At most 2 points worse than 1280.
2. The 95% interval of that difference does not go below 5 points worse (paired, screens drawn again 10,000 times).
3. No kind of target (normal, small, dense) more than 10 points worse.
4. Each of the two rounds alone also passes rule 1.

A size that fails is out, and the next bigger one is confirmed the same way. The rule is not softened afterwards.

**The candidate** is the smallest size that is, like every size above it, at most 2 points worse than 1280 on the 120 choosing questions, in reading and in pointing, with no kind of target more than 10 points worse. If none is, 1024 is confirmed anyway.

**Right** means:

- Reading: an accepted value stands in the answer. 13:57 may be said as 1:57 p.m., 27 as twenty-seven. Every wrong answer and a sample of the right ones are read by hand. A verdict changed by hand counts for the same answer at every size (`verdicts.json`).
- Pointing: the first pointer lands in the target, or at most 4 points outside it, and is nearer to it than to the neighbours marked for that question. The 24 old questions keep their old rule: 8 points, no neighbours.
- No pointer, or no answer, is wrong. A request that failed is asked again.

**Split** ([split.json](split.json), fixed seed): 8 real, 8 created and the 8 old flat screens to choose with; 12 real and 12 created stay unseen until the end.

**The 60 hardest** choosing questions are those with the most wrong answers over the five sizes; between equals, the smallest target.

## Changes since

**Changed after the 10 try-out questions, before any that count:** every question now follows a fixed "Hi." and "Hello!", the same for every size. It was meant to keep Oko's rules, about 9,000 tokens, in the cache. It hardly did: 75 of the first 261 requests found them there. The greeting stays, so that all questions are asked the same way. The try-out answers are not counted; the questions are asked again.

**Changed before the chat step:** the 20-turn chats run on one open connection, as in the app, instead of a new one per request.

**Changed after the first 249 answers:**

- The scorer took "December 18, 2026" for one number and did not know "percent" for "%". Two questions were marked wrong although the answers were right. The fix is the same for every size.
- Questions are asked one by one on one open connection, no longer four at once. Of the first 261 requests only 75 found Oko's rules in the cache, and a request cost about 1.7 credits by the price list. How much the open connection saves is not measured yet.
- The choosing part ends at 49 questions, which came in a shuffled order. By the rule above they name 896 px as the candidate. The kept-back questions and the pass mark stay as they were. The format step then takes those 49, not 60.
- The founder chose 1024 px for the app before the confirming part ran. That part therefore starts with 1024 as the candidate and asks 896, one step smaller, in the same run. 1280 stays the size to compare with.

## Predictions

- Reading holds at 1024, loses its first small grey text at 896, and is clearly worse at 768 and 640.
- Pointing at normal targets holds everywhere. Small and dense ones start to miss at 768.
- The candidate is 1024 or 896.
- JPEG 60 reads as well as 80; JPEG 40 loses small grey text. WebP 80 is about a quarter smaller than JPEG 80 and reads the same.
- A picture's tokens are within 5% of ceil(width/32) × ceil(height/32) × 1.2.
- On a 5K or ultrawide display a fixed 1280 is already too small for the small text, so the rule has to be a scale, not a width.
- A 1280 picture adds 0.1 to 0.3 s before the first word; going smaller wins back at most 0.1 s.
- Dropping a picture on the next turn is cheapest almost from the start, because in a turn with one call the answer behind the picture is new to the cache anyway. The first sums said turn 7.

## The questions

| Screens | How many | Questions | Where |
|---|---|---|---|
| Real, from the founder's Mac | 20 | 120 | `~/.oko/benchmarks/screenshot-size/real/`, only on that Mac |
| Created: menu bar, Dock, Stage Manager, photo wallpaper, overlapping windows | 20 | 120 | [screens/made/](screens/made/screens.json), drawn by `make/make_screens.py` |
| Flat ones of the [eval of 28 November](../../../../evals/screenshot-quality/README.md) | 8 | 24 | [screens/drawn/](screens/drawn/screens.json), pictures included |
| Created for a 5K and an ultrawide display | 8 | 48 | [screens/large/](screens/large/screens-large.json), drawn by `make/make_screens.py --large` |

Every real and created screen has three reading and three pointing questions: one normal target, one small one of 16 to 24 points, one in a dense row or the menu bar. The place of a created target comes from the page itself; on the real screens it was measured by hand and checked by eye. As sent, the real pictures weigh 218 to 423 KB (median 293) and the created ones 246 to 416 KB (median 294). The flat ones weigh about 90 KB, which is why they passed too easily.

Pictures and answers of the real screens are never committed; only counts are.
