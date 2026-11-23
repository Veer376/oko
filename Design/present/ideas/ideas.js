// The idea registry. Each section's cards live in cards/<section>.js; adding an idea is one
// entry in its section file.
//
//   { id, section, verdict, title, line, call, port: { status, today, needs }, duration, still, draw(ctx, t, env) }
//
//   verdict  design priority: 'first' | 'next' | 'later'
//   port     what moving it into the app takes, read from Sources/ (see PORT for the statuses)
//   t        seconds into the idea's loop (0 … duration)
//   still    the representative moment shown when Reduce Motion is on
//   env      { W, H, u, dark, ink, muted, counter, palette, pen, glow(t, start, done), layered(alpha, draw) }
import arrive from './cards/arrive.js';
import between from './cards/between.js';
import drawing from './cards/drawing.js';
import react from './cards/react.js';
import acts from './cards/acts.js';

export const SECTIONS = [
  { id: 'arrive', title: 'How a mark arrives', line: 'The stroke itself: its shape, its light, when it lands, and text written in.' },
  { id: 'between', title: 'Between marks', line: 'What connects one mark to the next, so the eye never has to hunt.' },
  { id: 'drawing', title: 'Drawing on the thing itself', line: 'line() and highlight() put the meaning on the words; two compositions need nothing new or can’t be done yet.' },
  { id: 'react', title: 'Guided steps, reactions and exits', line: 'Marks that wait for the user, notice them, and leave in a way that says why.' },
  { id: 'acts', title: 'When Oko acts for you', line: 'click(), type_text() and press_key() move the pointer and keys themselves; the marks show what Oko did and stop when you take over.' },
];

/** Migration statuses, in the order the summary lists them. */
export const PORT = {
  ready: { label: 'Yes, build now', line: 'Everything it needs is in the app. Only the drawing changes.' },
  small: { label: 'Yes, one small hook', line: 'Buildable now with one small addition to code that exists; the card names it.' },
  new: { label: 'Not yet', line: 'Needs something the app doesn’t have: word timing from speech, or a way to aim the eyes.' },
  blocked: { label: 'No', line: 'The app can’t know what this needs.' },
};

export const IDEAS = [...arrive, ...between, ...drawing, ...react, ...acts];
