# Keeping or dropping old pictures

**Replace a picture with a note on the next turn, as Oko does today.** From sums and Oko's own records; real 20-turn chats have not confirmed it yet (steps `chats`, `earlier` and `wait` of the [benchmark](README.md)).

`python3 drop_maths.py` prints every table, also for Claude's prices. Prices are the official ones of 22 December 2026.

| Size | Tokens | Keep all, 100 turns | Note next turn, 100 turns | Keep all, 1 call in 6 cold | Note, 1 call in 6 cold |
|---|---|---|---|---|---|
| 1280 | 1,248 | $2.32 | $2.14 | $5.87 | $4.82 |
| 1024 | 807 | $1.80 | $1.70 | $5.03 | $4.38 |
| 896 | 639 | $1.60 | $1.53 | $4.71 | $4.21 |
| 768 | 461 | $1.39 | $1.36 | $4.38 | $4.03 |
| 640 | 312 | $1.22 | $1.21 | $4.09 | $3.89 |

Input only, gpt-6.3-astra at API prices, chats of 10 turns, 200 tokens of text a turn, one call per turn.

- **Measured:** a picture costs exactly the tokens of the formula. Between the five sizes the reported input differed by 442, 168, 178 and 148 tokens; the formula says 441, 168, 178 and 149.
- **Measured, in Oko's records of 18 to 22 December (88 calls that followed another in the same chat):** the last answer was never in the cache. In 55 the cached part was exactly the request before, in 23 it was shorter, and 10 found the cache cold.
- **So** in a turn with one call there is almost nothing behind the picture that has to be read again, and the note is cheaper from turn 2 at 1280 px, 3 at 1024, 4 at 896, 6 at 768 and 9 at 640. The first sums counted the answer as read again and said turn 7.
- **The exception:** turns with tools. With 2,200 tokens in 3 calls, keeping every picture is cheaper for 14 turns at 1280 px, but only if the cache never goes cold; with 1 call in 6 cold it is 2 turns.
- **Measured on Claude Haiku 5.5:** the note does not harm answers about an earlier screen, 29 of 30 right as with the picture kept, but they take 1.5 s longer ([table](README.md#claude-haiku-55)).
- **Still open:** two real chats of 20 turns, the same question on gpt-6.3-astra, and how much later the first word comes with 5 and 10 pictures in the chat.
