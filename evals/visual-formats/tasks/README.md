# Tasks

Drafts. Replace them with what you actually ask Oko, and fill in `how_often` for each. Data is made up or approximate.

| Task | The user says | Needs | Used in |
| --- | --- | --- | --- |
| [01](01-percent.json) | What's 18 percent of 2,400? | Nothing | Q5 |
| [02](02-time.json) | What time is it in Tokyo? | Nothing | Q5 |
| [03](03-error.json) | What does this error mean? | Screen marks | Q5 |
| [04](04-cold-brew.json) | How do I make cold brew? | Words | Q1, Q2, Q3, Q5 |
| [05](05-laptops.json) | MacBook Air or MacBook Pro for video editing? | Words | Q1, Q2, Q3, Q4, Q5 |
| [06](06-note.json) | Make a note: call the dentist, buy bread, renew my passport. | Words | Q3, Q5 |
| [07](07-formula.json) | What's the formula for compound interest? | Words | Q3, Q4, Q5 |
| [08](08-gold.json) | My gold is down about 19 percent. Show me gold… | A chart | Q2, Q3, Q4, Q5 |
| [09](09-spending.json) | Where did my money go this month? | A chart | Q1, Q3, Q4, Q5 |
| [10](10-electricity.json) | Has my electricity bill gone up this year? | A chart | Q3, Q5 |
| [11](11-population.json) | How have India's and China's populations changed since 1975? | A chart | Q3, Q4, Q5 |
| [12](12-dns.json) | How does DNS work? | A diagram | Q1, Q2, Q3, Q5 |
| [13](13-llm-video.json) | Explain LLMs to me. (A video is paused on screen.) | A diagram | Q3, Q5 |
| [14](14-tcp-udp.json) | What's the difference between TCP and UDP? | Words or a diagram | Q3, Q5 |
| [15](15-weekday.json) | What day is 27 March 2027? | Nothing (a small calendar is fine too) | Q5 |
| [16](16-plan-day.json) | Plan my day: gym at 7, standup at 10, lunch with Sam at 1… | Words | Q3, Q5 |

## Fields

- `say`: what the user says.
- `screen`: the made-up screenshot sent with it. See [screens](../screens/README.md).
- `given`: data added to the request as if Oko had already fetched it, one line per entry. Empty when there's none.
- `needs`: what the answer needs, from the table in [shared.md](../formats/shared.md). It's one or more of `none` (nothing), `screen` (screen marks), `words`, `numbers` (a chart) and `connections` (a diagram).
- `good_answer`: what a good answer looks like, for your review.
- `point_at`: for tasks that point at parts, what the marks should land on.
- `used_in`: the questions that use it.
- `how_often`: yours to fill in, as `daily`, `weekly` or `rarely`.

To add a task, copy a file, give it the next number, and add it to the table and to the questions it belongs in.
