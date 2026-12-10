// Keeps a canvas body on what the voice is on, unless the person has scrolled it themselves.
// The native page uses it; a canvas here is the stage's record ({ body, bodyH }).
//
//   an answer grows the body past its height  → scroll to the new end, keeping what is lit in view
//   the spoken sentence lights rows off show  → the least scroll that shows them (their top, when
//                                               they are taller than the body)
//   the person scrolls away during an answer  → that canvas is left alone until they scroll back to
//                                               the end or the next answer starts (answerStarted);
//                                               a late statement of the same answer
//                                               (answerContinued) keeps it alone
//   the person presses something on a canvas  → the same: a reveal that grows the body (touched)
//                                               leaves it where they have it
//   a scroll this module started              → not the person's while the body is between where it
//                                               began and where it was sent (until OWN_SCROLL_MS, or
//                                               for good once it is there), so it neither pauses
//                                               following nor counts as a touch; a scroll the other
//                                               way, or past the target, is the person's at once
//   the body grows into its height, or loses  → the browser pulls scrollTop up to the new end; that is
//   content, after it was scrolled               layout, not the person, so it is not a touch either
//
//   body 400 tall, rows at 0…1200, the voice lights 900…960:
//     scrollTop 0 → 960 − 400 + 12 = 572                          lit rows at the foot of what shows
//   then the next sentence's row arrives at 1200…1260 (the body grew to 1260):
//     scrollTop 572 → min(end 860, lit top 900 − 12 = 888) = 860   the new end; the lit rows stay on show

const OWN_SCROLL_MS = 1500; // the longest a scroll this module started counts as its own while on its way there
const ROOM = 12;            // space kept above lit rows brought into view
const AT_END = 4;           // a body scrolled to within this of its end is at the end

export class ScrollFollow {
  /** `smooth()` says whether scrolls may animate (false under Reduce Motion). */
  constructor({ smooth = () => true } = {}) {
    this.smooth = smooth;
    this.states = new WeakMap();
    this.answering = false;
  }

  state(c) {
    let s = this.states.get(c);
    if (!s) {
      s = { lastBodyH: 0, lastTop: 0, ownUntil: 0, from: 0, target: null, paused: false, litTop: null };
      this.states.set(c, s);
    }
    return s;
  }

  /** A new answer began: following starts again on every canvas the person had scrolled away from. */
  answerStarted(canvases) {
    this.answering = true;
    for (const c of canvases) this.state(c).paused = false;
  }

  /** The person pressed something on this canvas (a reveal, an ask): following leaves it alone until
   *  the next answer starts, so what they opened stays where they have it. */
  touched(c) {
    this.state(c).paused = true;
  }

  /** A statement arrived: its answer is running, even after Oko heard it end, and pauses hold. */
  answerContinued() {
    this.answering = true;
  }

  answerEnded(canvases) {
    this.answering = false;
    for (const c of canvases) this.state(c).litTop = null;
  }

  /** A body scrolled. Returns true when the person scrolled it, false when this module did. */
  scrolled(c) {
    const s = this.state(c), top = c.body.scrollTop, up = top < s.lastTop;
    s.lastTop = top;
    if (up && c.body.scrollHeight - c.body.clientHeight - top <= 1) return false; // pulled to a nearer end
    if (s.target !== null) {
      const between = top >= Math.min(s.from, s.target) - 1 && top <= Math.max(s.from, s.target) + 1;
      if (between && (performance.now() < s.ownUntil || Math.abs(top - s.target) <= 1)) return false;
      s.target = null;
    }
    if (this.answering) s.paused = !atEnd(c.body);
    return true;
  }

  /** The body's height was set. When an answer made it taller than it shows, follow the new end. */
  grown(c) {
    const s = this.state(c), body = c.body;
    const grew = (c.bodyH || 0) > s.lastBodyH;
    s.lastBodyH = c.bodyH || 0;
    if (!grew || !body || !this.answering || s.paused || c.collapsed) return;
    let top = body.scrollHeight - body.clientHeight;
    if (s.litTop !== null) top = Math.min(top, s.litTop - ROOM);
    if (top > body.scrollTop + 1) this.scrollTo(c, top);
  }

  /** What the spoken sentence lit spans `top`…`bottom` in body content points; bring it on show. */
  bringIntoView(c, top, bottom) {
    const s = this.state(c), body = c.body;
    s.litTop = top;
    if (!body || s.paused || c.collapsed) return;
    const shown = body.clientHeight;
    const from = body.scrollTop;
    if (top >= from && bottom <= from + shown) return;
    const target = bottom - top + ROOM > shown ? top - ROOM : bottom - shown + ROOM;
    this.scrollTo(c, Math.max(0, Math.min(target, body.scrollHeight - shown)));
  }

  scrollTo(c, top) {
    const s = this.state(c);
    s.from = c.body.scrollTop;
    s.target = Math.max(0, Math.min(top, c.body.scrollHeight - c.body.clientHeight));
    s.ownUntil = performance.now() + OWN_SCROLL_MS;
    if (typeof c.body.scrollTo === 'function') c.body.scrollTo({ top, behavior: this.smooth() ? 'smooth' : 'auto' });
    else c.body.scrollTop = top;
  }
}

function atEnd(body) {
  return body.scrollHeight - body.clientHeight - body.scrollTop <= AT_END;
}
