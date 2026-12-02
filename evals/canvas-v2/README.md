# Canvas v2 tasks

Twenty-two things a user says to Oko, kept fixed so that each canvas change (the prompt, lighting, components, buttons, scripts) can be judged on the same questions. The plan they serve is in [Canvas v2: decisions](../../docs/oko-alive/canvas-v2.md).

**Status, 2 December 2026:** run once, on gpt-6.2-sol at medium effort: [2026-12-02-canvas-v2-sol-medium](../visual-formats/runs/2026-12-02-canvas-v2-sol-medium/). All 21 answered and each is drawn into a sheet of pictures over time. Claude's review of it is that run's [analysis.md](../visual-formats/runs/2026-12-02-canvas-v2-sol-medium/analysis.md); the founder has not reviewed it. The brief written for an agent's review is `analysis-prompt.md`.

- **Tasks 08 and 09 were sent with the wrong screen.** They say a scatter plot is on screen, but they were sent with the Notes shopping list and no points, so the model rightly said it could not see a graph. They need a screen that shows the plot before they can be judged.
- An earlier attempt at low effort was refused for every task, because the ChatGPT account had reached its usage limit. It left no answers.

## Running them

The tasks are run by the [visual formats](../visual-formats/README.md) runner and seen in its viewer. `prepare.py` writes the run into that eval's `runs/` folder, with the app's own prompt and nothing swapped.

```sh
python3 evals/canvas-v2/prepare.py --name canvas-v2-sol-medium --model gpt-6.2-sol --effort medium
python3 evals/visual-formats/run.py run evals/visual-formats/runs/<date>-canvas-v2-sol-medium
node evals/visual-formats/check_engines.mjs --run <date>-canvas-v2-sol-medium --contact-sheets
python3 evals/visual-formats/make_contact_sheets.py evals/visual-formats/runs/<date>-canvas-v2-sol-medium
```

Quit your Oko before the second line: the run uses its sign-in. The last two lines draw each answer over time into `contact_sheets/`, for a reviewer that cannot open the viewer. 

- A task with no `screen` is sent with the plain desktop screen.
- A task that `follows` another is sent as a conversation: the earlier task's turn, then its own words. Its answer file holds both turns.

## The format test

[page-format/](page-format/README.md) sends the same tasks in other ways of writing a canvas (`--format bare|say|page`), one format a run, and scores the raw replies by script.

## The lighting cases

[lighting-cases/](lighting-cases/README.md) holds five hand-written answers for judging whether lighting a part while its sentence is spoken helps. They are played in the viewer with the light on and off.

## Where the tasks come from

- **Ten are the founder's own questions,** copied word for word from Oko's logs of 30 November 2026, speech slips included.
- **One is the founder's question of 2 December 2026,** copied from the logs: the answer drew a court with nobody on it.
- **One is a question the founder described on 1 December 2026,** where the answer missed the point. Its wording is rebuilt from their description, because the answer was not found in the logs.
- **Ten are added** so that every kind of content and every planned v2 feature is asked for at least once.

Data marked "made-up" is invented for the task. A good answer uses only what is given.

## The tasks

| Task | The user says | From | What it tests |
| --- | --- | --- | --- |
| [01](tasks/01-outdoor-fifty.json) | What are the outdoor activities I can have as a group like fifty people? | Logged | a set of similar things, a recommended one, nothing spoken before the canvas |
| [02](tasks/02-visualize-me.json) | Visualize me. | Logged | a follow-up that changes the form, ask button |
| [03](tasks/03-explain-screen.json) | Can you explain to me what's going on in here? | Logged | marks on the real screen, no canvas needed |
| [04](tasks/04-activity-better.json) | Can you explain me this activity and visualize it better? | Logged | an order, one number that matters, a diagram |
| [05](tasks/05-lawn-games.json) | And can you explain like ye these are the games like Cornhole Ring Tours or what are these? | Logged | a set of similar things that are not choices, icons that tell things apart, speech-slip repair |
| [06](tasks/06-atoms.json) | Hey, explain me how the atoms work. Visualize me. | Logged | a picture that grows, a word lighting a thing |
| [07](tasks/07-what-can-you-do.json) | Tell him what you can do, all the things you can do. | Logged | a set of similar things, ask buttons |
| [08](tasks/08-redraw-graph.json) | Redraw this whole graph with clean visuals. | Logged | a scatter chart, given data only |
| [09](tasks/09-give-icons.json) | Give them icons as well. | Logged | a follow-up that changes one thing, icons |
| [10](tasks/10-video-type.json) | What type of videos these are? | Logged | speak, do not show |
| [11](tasks/11-subscription-saving.json) | How much do I save in a year if I cancel a 649 rupee a month subscription? | Added | one number that matters |
| [12](tasks/12-phones-compare.json) | Compare these two phones for camera, battery and price. | Added | a table, a recommended one |
| [13](tasks/13-passport-steps.json) | How do I renew my passport? | Added | an order, a caveat that stays visible, a link |
| [14](tasks/14-person-report.json) | Give me a quick report on Ada Lovelace. | Added | a header for a person, events in order, sources |
| [15](tasks/15-electricity-trend.json) | Has my electricity bill gone up this year? | Added | a chart, one number with its change, a word lighting a thing |
| [16](tasks/16-delete-caches.json) | Is it safe to delete the Caches folder in my Library? | Added | speak first, a caveat that stays visible |
| [17](tasks/17-sip-calculator.json) | If I invest 10,000 a month at 12 percent, what do I have in ten years? Let me change the numbers. | Added | a small script, a curve calculated, not invented |
| [18](tasks/18-laptops-links.json) | Find me three good laptops under 80,000 rupees. | Added | a set of similar things, a recommended one, links, ask button |
| [19](tasks/19-salary-split.json) | Break down where my salary goes each month. | Added | several numbers, a word lighting a thing |
| [20](tasks/20-engine-cycle.json) | How does a four-stroke engine work? | Added | a picture that changes step by step, a reveal button |
| [21](tasks/21-nifty-today.json) | Show me the chart of the Nifty. | Founder, 1 Dec | a chart with its change, colour and an arrow for up or down, the answer seen first |
| [22](tasks/22-game-roles.json) | Show me how to play badminton with every role. | Logged, 2 Dec | a drawing of the thing itself, parts labelled on it, a reveal button or ask buttons |

## Fields

| Field | Meaning |
| --- | --- |
| `say` | What the user says |
| `source` | `logged 30 Nov 2026`, `founder 1 Dec 2026` (described by the founder, wording rebuilt) or `added` |
| `screen` | Which made-up screen from `../visual-formats/screens/` the task is sent with, if any |
| `follows` | The task this one continues, for follow-ups |
| `given` | Facts the model is handed. It must not invent others |
| `tests` | What the task is there to exercise |
| `good_answer` | What a good answer looks and sounds like |
| `watch_for` | The failures this task tends to show |
| `how_often` | For the founder to fill in: how often they ask something like this |

## How they are judged

By hand, one answer at a time, as in the other evals: nothing is scored automatically. An agent's review is a second reading, not a score. For each answer, compare it with `good_answer` and tick any `watch_for` that happened.
