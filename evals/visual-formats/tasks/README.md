# Tasks

Drafts. Replace them with what you actually ask Oko, and fill in `how_often` for each. Data is made up or approximate.

| Task | The user says | Needs | Used in |
| --- | --- | --- | --- |
| [01](01-percent.json) | What's 18 percent of 2,400? | Nothing | Q1 |
| [02](02-time.json) | What time is it in Tokyo? | Nothing | Q1 |
| [03](03-error.json) | What does this error mean? | Screen marks | Q1 |
| [04](04-cold-brew.json) | How do I make cold brew? | Words | Q1, Q2 |
| [05](05-laptops.json) | MacBook Air or MacBook Pro for video editing? | Words | Q1, Q2 |
| [06](06-note.json) | Make a note: call the dentist, buy bread, renew my passport. | Words | Q1 |
| [07](07-formula.json) | What's the formula for compound interest? | Words | Q1, Q2 |
| [08](08-gold.json) | My gold is down about 19 percent. Show me gold… | A chart | Q1, Q2 |
| [09](09-spending.json) | Where did my money go this month? | A chart | Q1, Q2 |
| [10](10-electricity.json) | Has my electricity bill gone up this year? | A chart | Q1 |
| [11](11-population.json) | How have India's and China's populations changed since 1975? | A chart | Q1 |
| [12](12-dns.json) | How does DNS work? | A diagram | Q1, Q2 |
| [13](13-llm-video.json) | Explain LLMs to me. (A video is paused on screen.) | A diagram | Q1 |
| [14](14-tcp-udp.json) | What's the difference between TCP and UDP? | Words or a diagram | Q1 |
| [15](15-weekday.json) | What day is 27 March 2027? | Nothing (a small calendar is fine too) | Q1 |
| [16](16-plan-day.json) | Plan my day: gym at 7, standup at 10, lunch with Sam at 1… | Words | Q1 |
| [17](17-html-rendering.json) | Explain how HTML gets rendered on the screen. | Diagram + words | Q1, Q2 |
| [18](18-diagram-on-screen.json) | Explain this architecture diagram to me. | Screen marks | Q1 |
| [19](19-home-architecture.json) | Show me a few floor plan architectures I could use for my home and which one fits best. | Diagram + words | Q1 |
| [20](20-word-meaning.json) | What does 'idempotent' mean here? | Screen marks | Q1 |
| [21](21-atom-structure.json) | Explain how an atom is structured — the nucleus, protons, neutrons, and electrons. | Diagram + words | Q1, Q2 |
| [22](22-arithmetic.json) | Walk me through 347 times 28 step by step. | Words | Q1 |
| [23](23-fourier-transform.json) | Explain how the Fourier transform works — derivation, equation, and applications. | Diagram + words | Q1 |
| [24](24-code-snippet.json) | Show me how a Python docstring works with a short example. | Words | Q1, Q2 |
| [25](25-dense-pipeline.json) | Trace CDN -> LB -> API -> Redis cache hit vs. miss -> DB. | Diagram | Q1 |
| [26](26-bell-curve.json) | Show me a bell curve and explain 1, 2, and 3 standard deviations. | Chart + diagram | Q1 |
| [27](27-long-wrapping-card.json) | Compare REST, GraphQL, and gRPC across payload, streaming, browsers, and use cases. | Words | Q1, Q2 |
| [28](28-screen-to-note.json) | Summarize the key points from this article on screen into a checklist I can keep. | Screen + words | Q1 |
| [29](29-simple-unit.json) | Convert 72 degrees Fahrenheit to Celsius. | Nothing | Q1 |
| [30](30-wifi-check.json) | Is my Wi-Fi connected right now? | Screen marks | Q1 |

### Several visuals and arrows between them

Tasks 31–51 push past one visual: several visuals linked by arrows, a visual linked to what's on screen, and single visuals dense enough to break a careless layout. A good answer needs at least the number of visuals in the Visuals column.

| Task | The user says | Needs | Visuals | Used in |
| --- | --- | --- | --- | --- |
| [31](31-db-tables.json) | Show me how these tables connect, and how I'd find everything Asha ordered. | Diagram | 4, arrows field to field | Q1, Q2 |
| [32](32-phone-plans.json) | Which of these phone plans is cheapest over two years? | Words + chart | 2, chart to table | Q1 |
| [33](33-equations.json) | Solve 2x + y = 7 and x − y = 2, and show me what the answer means on a graph. | Words + chart | 2, step to graph | Q1 |
| [34](34-photosynthesis.json) | How are photosynthesis and respiration connected? | Diagram | 2, arrows both ways | Q1 |
| [35](35-fibonacci.json) | Why is the simple recursive Fibonacci so slow, and how does memoization fix it? | Diagram + words | 2, tree to table | Q1 |
| [36](36-stack-trace.json) | My script crashed. Show me where it went wrong. | Words + diagram | 3, stack to code | Q1, Q2 |
| [37](37-lease-changes.json) | My landlord sent a new lease. What changed from the old one? | Words | 2, old to new | Q1 |
| [38](38-loan-or-invest.json) | I have $10,000. Should I pay off my car loan or invest it? | Chart + words | 2, card to chart | Q1 |
| [39](39-lisbon-trip.json) | Plan my three days in Lisbon, and keep a packing list I can check off. | Words + chart | 3, plan to chart, list kept | Q1, Q2 |
| [40](40-merge-rebase.json) | What's the difference between merging and rebasing my feature branch? | Diagram | 3, before to after | Q1 |
| [41](41-cache-on-screen.json) | Where would a cache go in this? (An architecture diagram is on screen.) | Screen + diagram | 1, panel to screen | Q1, Q2 |
| [42](42-retry-on-screen.json) | Show me what happens when a payment request gets retried, using these practices. | Screen + diagram | 1, steps to screen | Q1 |
| [43](43-formula-on-video.json) | What does that formula on the board mean? (A video is paused on screen.) | Screen + words + chart | 2, panel to screen | Q1 |
| [44](44-recipe-from-list.json) | Can I make shakshuka with what's on my list? What am I missing? | Screen + words | 1, screen to panel | Q1 |
| [45](45-failed-checkout.json) | My test checkout failed. Show me where it broke. | Diagram | 1, four lanes | Q1, Q2 |
| [46](46-neural-network.json) | Show me how a tiny neural network turns inputs into a prediction. | Diagram | 1, 20 connections | Q1 |
| [47](47-merge-sort.json) | Show me how merge sort sorts 38, 27, 43, 3, 9, 82, 10. | Diagram | 1, seven-wide tree | Q1, Q2 |
| [48](48-bill-to-law.json) | How does a bill become a law in the US? | Diagram | 1, with a loop back | Q1 |
| [49](49-launch-plan.json) | Here's my app launch plan. When's the earliest we can launch, and what can't slip? | Chart + diagram | 1, timeline with dependencies | Q1 |
| [50](50-mind-map.json) | Help me brainstorm a 10-minute talk on working remotely. | Diagram + words | 1, mind map | Q1 |
| [51](51-bubble-sort-animation.json) | Explain bubble sort to me in an animation. | Chart, changing with each sentence | 1, redrawn per step | Q1 |

## Fields

- `say`: what the user says.
- `screen`: the made-up screenshot sent with it. See [screens](../screens/README.md).
- `given`: data added to the request as if Oko had already fetched it, one line per entry. Empty when there's none.
- `needs`: what the answer needs, from the "when to build a canvas" table in [canvas.md](../formats/canvas.md). It's one or more of `none` (nothing), `screen` (screen marks), `words`, `numbers` (a chart) and `connections` (a diagram).
- `panels`: tasks 31–50 only. The fewest separate visuals a good answer uses.
- `links`: tasks 31–50 only. Each arrow that has to cross from one visual to another, or from a visual to something on screen, written as "from → to". Empty when the task is one dense visual.
- `good_answer`: what a good answer looks like, for your review.
- `point_at`: for tasks that point at parts, what the marks should land on.
- `used_in`: the questions that use it: Q1 for every task, Q2 for the 16 whose words are compared blind.
- `how_often`: yours to fill in, as `daily`, `weekly` or `rarely`.

To add a task, copy a file, give it the next number, and add it to the table.
