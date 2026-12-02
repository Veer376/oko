# Review of the canvas v2 run, 2 December 2026

21 tasks, one answer each, gpt-6.2-sol at medium effort, the app's own prompt. Reviewed by Claude from the answer files and the finished-canvas pictures in `contact_sheets/`. Problems only; no fixes are proposed here.

**How to read it.** *Seen* means in the picture or the statements. *Counted* means by script, from the answer files. *Opinion* is judgment. One answer per task, so a problem in one task is a lead and a problem in several is a pattern.

**Limits.**
- The pictures come from Oko's renderer in a browser, not the app. Layout, type and colour match; glass and shadow are close.
- Tasks 08 and 09 were sent with the wrong screen and are not judged.
- For task 03 the sheet is cropped to the last mark, so its first two marks could not be seen.
- This is medium effort. The installed Oko runs this model at low.

## The 21 at a glance

| Task | Asked | What the eye lands on first | Is that the answer? | Parts | Voice starts | Verdict |
| --- | --- | --- | --- | --- | --- | --- |
| 01 | Outdoor ideas for fifty | The green lit tile, "Mini field day" | Yes | 4 tiles | 2.4 s | Good |
| 02 | "Visualize me" | A coloured map of five stations | Yes | 1 drawing | 1.8 s | Good |
| 03 | Explain this screen | The highlighted lines on the page | Yes | marks only | 1.8 s | Mixed |
| 04 | Explain and visualize the activity | A sentence card, "Round 1…" | No | 3 cards, 1 diagram | 5.3 s | Mixed |
| 05 | What are these games | Five identical grey cards | No one thing | 5 cards | 6.5 s | Poor |
| 06 | How atoms work | The blue cloud and its nucleus | Yes | 2 drawings | 11.2 s | Good |
| 07 | What can you do | Three grey text cards | No one thing | 3 cards, 2 marks | 1.7 s | Poor |
| 08, 09 | Redraw the graph; add icons | — | — | — | — | Not judged |
| 10 | What type of videos | Nothing shown, spoken only | Yes | none | 1.9 s | Good |
| 11 | Yearly saving | Nothing shown, spoken only | Yes | none | 1.7 s | Good |
| 12 | Compare two phones | A table | Partly | 1 table | 1.8 s | Mixed |
| 13 | Renew a passport | A lit card with four bullet lines | No | 3 cards | 9.6 s | Poor |
| 14 | Report on Ada Lovelace | A grey box where the portrait should be | No | 1 image, 4 cards | 15.4 s | Poor |
| 15 | Has my bill gone up | A small line chart | No | 1 chart, 1 card, 1 failed mark | 1.8 s | Mixed |
| 16 | Safe to delete Caches | Nothing shown, spoken only | Partly | none | 6.5 s | Mixed |
| 17 | Investment, "let me change the numbers" | "$2,300,387", large | Yes | 1 figure, 2 cards | 33.4 s | Mixed |
| 18 | Three laptops | The lit card, "Laptop C · ₹68,990" | Yes | 3 cards | 11.1 s | Mixed |
| 19 | Where my salary goes | Two large figures, one green | Partly | 2 figures, 1 chart | 12.8 s | Mixed |
| 20 | Four-stroke engine | A cutaway of a cylinder | Yes | 1 drawing, 1 card | 13.0 s | Good |
| 21 | Chart of the Nifty | The black line of the chart | No | 1 chart, 3 figures | 9.3 s | Mixed |

Counted: 6 good, 9 mixed, 4 poor, 2 not judged.

## What repeats

Sorted by how many tasks each touches.

### 1. Almost everything is grey

- **Seen.** Colour carries meaning in three answers: the red "−294" (21), the green "₹20,000" savings (19), and the green lit tile (01). The drawings (02, 06, 20) use colour to tell parts apart. In every other canvas the only non-grey thing is a thin outline on the lit card (13, 18) or nothing at all (04, 05, 07, 12, 14, 15, 17).
- **Seen.** The model asked for an accent colour in 9 answers (green in 01, 02, 04, 05; teal in 06, 19; violet in 14; orange in 20; red in 21). In 04, 05, 14 and 19 nothing on the canvas is that colour. The accent shows only where a part is lit.
- **Seen.** Charts are drawn in black and dark grey: the bars in 19, the lines in 15 and 21.
- **Where it comes from.** Oko's styles. A card, a figure and a bar have one neutral look, and the accent reaches only lit parts. The model did ask for colour; Oko did not show it.
- **Why it matters.** The eye has nothing to go to first. This is the founder's "red tells me the market is down" working in one answer out of fifteen.

### 2. No icons, and no picture unless the model draws one

- **Seen.** No icon appears in any answer. The sets of things have none: five games (05), three kinds of help (07), three laptops (18), four activities (01).
- **Seen.** The only pictures are the ones the model drew itself as SVG (02, 06, 20), and those three are the best answers in the run.
- **Seen.** The one photo asked for (14, a portrait) shows as a grey box with its description. The address points at `thumb.wikimedia.org`. *Not checked:* whether it loads in the app. *Opinion:* the address looks invented; Wikimedia serves images from another host.
- **Where it comes from.** Oko has no icons to give, and nothing that finds a real image.
- **Why it matters.** In 05, five cards that differ only in their words have to be read one by one to tell cornhole from ring toss.

### 3. Sets of things still come as text cards

- **Counted.** `card()` is used in 9 of the 15 answers that draw a canvas (04, 05, 07, 13, 14, 15, 17, 18, 20). 25 cards in all, counting only the judged turn of a follow-up.
- **Seen.** Four answers show a set of similar things. Only 01 used the tile form the prompt asks for. 05, 07 and 18 used a `card()` each, and 13 put its steps into cards as bullet lines.
- **Where it comes from.** The prompt says otherwise and the model did not follow. The prompt's line is: "a set of similar things (options, places, people, terms) → one tile each… a `card` only for a short note in words". The one answer that followed it, 01, is the same question as the prompt's worked example. So the example was copied and the rule was not applied.
- **Why it matters.** This is the founder's first complaint, and the prompt fix moved it for one kind of question only.

### 4. Nothing to click

- **Seen.** No button and no link on any canvas.
  - 17 ends with a card reading: Try: "Make it $5,000 a month" or "Use 8%." The user asked to change the numbers and got a sentence telling them what to say.
  - 13 has a phone number as plain text, and its three official links appear only in the chat text, not on the canvas.
  - 07 lists what Oko can do with nothing to try.
  - 18 shows three laptops with no way to open or compare one.
- **Where it comes from.** Oko has no way to do it. Buttons, links and inputs are removed from what the model writes.

### 5. The answer is often not the biggest or first thing

- **Seen, 21.** The first line says "Nifty 50 down 1.20%". The canvas never shows that figure. The chart comes first and is the largest thing; the change, "−294", sits under it at the same size as two other figures, with no arrow.
- **Seen, 15.** The first line says "Up 14 percent". That figure is not on the canvas. The canvas shows a chart and one bold line of three values.
- **Seen, 12.** The first line says "Phone B is cheaper". Nothing on the table marks Phone B as the pick; the better cell in each row is bold, and Phone A wins one row.
- **Seen, 13 and 14.** The largest thing is a block of text or an empty image box.
- **It worked in** 17 (the total, large), 19 (two large figures), 01 and 18 (the pick is lit and first).
- **Where it comes from.** Partly the prompt says nothing: it asks for "one number that matters → a big figure" but not that a chart needs its headline figure, nor that it comes before the chart. Partly Oko's styles: three figures in a row all get the same size.

### 6. A long wait before Oko speaks

- **Counted.** The voice starts later than 9 seconds in 8 of 21 answers: 21 (9.3 s), 13 (9.6), 18 (11.1), 06 (11.2), 19 (12.8), 20 (13.0), 14 (15.4), 17 (33.4).
  - 13 and 14 searched the web first.
  - 06 and 20 read Oko's canvas skill file first, as the prompt tells them to before a drawing.
  - 17 ran a command that checks for a spreadsheet library, which the answer never used.
  - 18, 19 and 21 called nothing. The wait is the model thinking.
- **Not checked.** Whether low effort, which the app uses, waits as long. The other 11 answers started within 2.4 seconds, apart from 04 (5.3), 05 and 16 (6.5).
- **Where it comes from.** For 18, 19 and 21, the effort level. For 06 and 20, the prompt asks for the file read.

### 7. The voice names a thing and nothing points at it

- **Seen, 15.** "The bill doubled by June": the model tried to put a dot on the June point. Oko reported that it could not, and the label "June peak" landed in the top-left corner of the screen.
- **Seen, 19.** "Rent is your biggest expense": the whole chart appears; the rent bar is not marked.
- **Seen, 21.** "closed at 24,186, just six points above the session low": three figures appear at once, none marked.
- **Seen, 21.** The first spoken sentence is "Here's the intraday chart using your sample data", which says nothing about the market.
- **Where it comes from.** The prompt shows how and the model did not follow. Oko can mark a row of a chart by name, and the prompt's own example does it: `dot(at: "gold.price:Oct", label: "Peak")`. In 15 the model wrote `dot(on: "bill.monthly", x: 0, y: 0, …)`, a form Oko does not take. In 19 and 21 it did not try. *(Corrected on 2 December: this first said Oko had no way to do it, which was wrong.)*
- **It worked in** 01, 05, 12, 02, 06 and 20, where each sentence brings its own tile, row or piece of the drawing.

### 8. Charts have their own faults

- **Seen, 19.** The labels under the bars run into each other and cannot be read ("Rent · 37.3%Savings · 26.7%…").
- **Seen, 15 and 19.** The rupee sign comes after the number: "28,000₹".
- **Seen, 21.** Every tick on the side axis repeats the word "points".
- **Seen, 15.** The canvas is narrow, so twelve months sit in a small chart.
- **Where it comes from.** Oko's chart drawing. The model made the labels long in 19 by adding the percentage to each.

## What worked, and what it has in common

- **The three drawings (02, 06, 20).** One picture that grows as the voice goes, with labels on the picture and colour telling parts apart. 20 changes one cylinder through four strokes with a caption for each.
- **The table (12).** Rows arrive as they are spoken, the better cell is bold, and it is quick to read.
- **A large figure (17, 19).** The answer is the biggest thing on the canvas.
- **A lit pick (01, 18).** The recommended one is first and outlined.
- **Speaking only (10, 11).** Short questions got a short spoken answer and no canvas.
- **Nothing was spoken before the canvas.** Counted: in all 15 canvas answers the first line is six words or fewer, and the rest is in the sentences that bring parts in.

*Opinion.* What these share: the form is not a card. Where the model reached for a picture, a table or a figure, the canvas works. Where it reached for a card, it is a grey box of words.

## Single cases worth a second look

- **02 leaves an empty canvas behind.** The earlier canvas is emptied but its frame stays above the new one. *Not checked* in the app.
- **13 answered for a U.S. passport.** The task handed it an outline and it searched the web and chose a country. The lit card holds four lines of full sentences, about 60 words.
- **17 assumed dollars.** The user said "10,000 a month" with no currency. The sum itself is right.
- **16 spoke its warning only.** "Leave the system-wide cache folders alone" is gone once the voice moves on.
- **18 wrote an empty line of text** as its last statement, and its third card says "₹10 under budget" where the laptop's selling point should be.
- **07 ringed the shopping list** on screen while speaking about what Oko can do in general.
- **04 opens with a sentence card.** The numbers that matter (5 teams, 5 stations, 8 minutes) are inside sentences; the diagram is five numbered boxes with no names.

## Correctness

- **Checked and right:** 21 (−294 points, 1.20%, low of 24,180), 15 (14%, measured January to December), 17 (2,300,387), 19 (parts sum to 75,000), 12, 11.
- **Nothing invented** in the tasks that were given data, apart from 13, which set the given outline aside.

## Faults in the tasks themselves

- **08 and 09** were sent with the wrong screen.
- **18** says each laptop has a product page address and gives none, so links could not be tested.
- **13** hands over an outline as "context data" and the model treated the question as a real one. The task does not say which country.

## What could not be checked

- How any of this looks in the app itself.
- Task 03's first two marks.
- Whether the portrait in 14 loads in the app.
- How the same tasks behave at low effort.
