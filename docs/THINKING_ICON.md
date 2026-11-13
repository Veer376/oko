# Thinking activity icon

The native notch uses the three-dot Tumble icon while the agent is working
without an active tool. Real tool activity retains its own icon; idle has no
activity glyph. Connecting and other preparation states retain their loading cue.

The 2.05-second cycle gathers the dots, turns them 120 degrees, and opens them
with a small overshoot. The equilateral arrangement makes the cycle boundary
visually continuous. Reduced motion uses the static three-dot arrangement.
Artwork and motion originate in `Design/icons/icons.js` and `Design/icons/icon-motion.json`;
scripts/generate-signature-icons.py produces native artwork, motion and CSS.
