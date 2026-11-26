---
maintenance: Keep one short, self-contained bullet per improvement. Say what works today and what would be better. Leave the design for later discussion. Problems that are wrong, not just improvable, go in open_issues.md.
---

# Open improvements

## Marks on a canvas

Marks that point into a canvas (`ring(at:)`, `highlight`, `dot(at:)`) are drawn by the canvas page since 26 November 2026 and work in the app. Seen live on 27 November: they work, and the strokes and the overall feel can be better.

- The canvas stroke is plainer than the pen Oko uses on the screen: even width instead of tapered ends, no lit nib or coloured head while it draws, and each mark appears on its own instead of one pen travelling between them. An answer that marks both the screen and a canvas shows two different pens.
- Labels on a canvas mark are ordinary pills; the screen pen draws its labels.
- A canvas mark appears when its sentence starts; the screen pen spreads its marks across the spoken sentence.
- A full JavaScript version of the pen exists in the stroke lab (`Design/present/ideas/`). Whether it can be reused in the canvas page has not been checked.
- A line or arrow with one end on a canvas and the other on the screen is not drawn. The page reports it as an issue. The "Diagram + screen link" example in the prompt uses one.
- `point_cursor(at:)` on a canvas part is not drawn; it is recorded as `stageMarkNotDrawn`.
- A mark shows above another canvas that overlaps the one it belongs to.
- Canvas marks were checked in the Browser pane and in the app by eye, not by an automated check inside Oko's own web view.
