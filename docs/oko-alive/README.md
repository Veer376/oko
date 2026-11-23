# Oko alive

How the agent acts and shows things on the user's screen while it talks. A design discussion started on 20 November 2026. Nothing here is built yet. What the agent writes to build a visual is specified in [Canvas](canvas.md).

## The points

1. **Action or presentation.** An action does something: open, copy, run. A presentation shows something.
2. **What an action returns.**
   - **Nothing.** Open, copy.
   - **Kept for later.** The result goes into the conversation without a new model call, so the agent knows it next turn.
   - **Continue now.** The agent needs the result to decide what to do next: run a command, search.

   Presentations use the same three. Usually "kept for later", as in "card shown".
3. **Two kinds of presentation.**
   - **On the screen.** Drawn over what is already there, such as a ring around a button.
   - **On its own surface.** A card, board, UI or 3D view.
4. **Lifecycle.** It lives for one sentence, one answer, the conversation, or until the user closes it (pinned). It ends when the user closes it, it times out, a new chat starts, or the screen changes under it.
5. **Timing and speech.** It appears as early as possible, in step with the voice. It also works without a voice: a typed question, or Oko muted.
6. **What a drawing is attached to.** The screen goes wrong when you scroll or a video plays. A card's own parts stay right.
7. **Interaction.** Some stays in the card, like hovering for a price. Some goes to the agent as a question. Some runs an action, like an Open button.
8. **Who builds it.** Either Oko's ready-made pieces, which the agent fills in, or the agent drawing freely. This decides polish, speed and safety.
9. **Where it appears.** Which screen and next to what. It never takes keyboard focus or blocks clicks.

How the agent sends each item, as an Oko block or a function call, is decided per item using the three results in point 2.

## Use cases

- **Explain over a video.** "Explain LLMs to me", while a video about LLMs plays.
- **Calendar.** "What day is 27 March 2027?"
- **Gold.** "My gold is down about 19%. Show me gold, where my loss stands and how far it could fall." The user can use the chart.

## How it works: the calendar (draft)

The design for one case. The parts are general, so other cards follow the same pattern.

**One function call per visual answer.** The agent calls `present` once, with the whole answer as ordered steps:

```json
{"steps": [
  {"step": "say",  "text": "Saturday"},
  {"step": "card", "id": "march", "kind": "calendar", "month": "2027-03"},
  {"step": "mark", "on": "march", "at": "2027-03-27", "label": "Saturday, 27 March"}
]}
```

This is real model output (`gpt-6.2-sol`, low effort, Oko's prompt).

1. **Action or presentation.** `present` is the presentation function. Actions stay separate.
2. **Result.** Oko records "shown" and does not call the model again. Every call needs a recorded result in the next request anyway, so the real choice is only *stop* or *continue*.
3. **Kind.** A card.
4. **Lifecycle.** Shown for the answer. It stays while hovered and fades a few seconds after the voice ends. Pinning keeps it; a new chat clears it. A later `present` with the same card id brings it back.
5. **Speech.** Each `say` step is a numbered line. The voice tags its audio with the line number, and the player announces when each line starts playing. A card appears as soon as its step arrives. A mark appears when the `say` before it starts. With no voice, lines go by at reading pace.
6. **Attached to.** The date on the card (`at`), not pixels. The calendar knows where the date is.
7. **Interaction.** The card handles its own interactions, like flipping months. The panel never takes keyboard focus.
8. **Who builds it.** Oko's calendar. The agent fills in only the month and the marks. Each card type is a view, its fields, and one prompt line saying when to use it.
9. **Where.** Under the notch, on the screen in use.

Left out for now: drawing over other apps. Neither the model's aim from a screenshot nor detecting when the screen changes underneath has been shown to work.

## What the probes showed (20 November)

- **Several small calls in one reply don't work.** Given `show_calendar` and `mark` as separate functions, the model made one call and stopped, 12 of 12 times. It waits for a result after a call.
- **One `present` call works.** It was used for 6 of 6 calendar asks and 0 of 3 math asks. Steps came in order, with `say` before each `mark`. The weekday and Easter dates were right every time. In 2 of those 6 replies, the marks put the card name and the date in the wrong fields (`id` and `on` instead of `on` and `at`), so the schema needs one shape per step type.
- **Arguments stream in small pieces.** The first spoken line was complete 3.4–5.2 s after the request, and the whole call took 4.9–9.3 s.
- **A text block of calls also worked:** 20 statements, none broken. On the gold case it was faster, 7.5–8.0 s against 10.1–10.7 s for the function call, because the flat function schema repeats every empty field.

## Open questions

- How to pause a video reliably. The play/pause key only toggles, and since macOS 15.4 apps can't read what is playing. Fallback: draw on a still of the frame, laid over the video.
- Which price data source to use for gold.
- Calendar: the agent says the weekday itself. If it is wrong, the voice and the card disagree. Asking Oko first costs one more model call.
- What the agent writes when Oko builds a visual. The first runs ruled out SVG and showed drawing with coordinates streams fastest. The current answer is the [canvas functions](canvas.md): Oko's canvas, filled with cards, charts and arrows by name. The [visual formats eval](../../evals/visual-formats/README.md) tests them, and HTML for the words, before anything is built in Swift.
