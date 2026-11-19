# Notch request growth — 30 October 2026

The fixed 80-percent outer column was correct, but the inner label's infinite-width leading frame stretched even a two-letter request across that column. Removing that inner expansion restores intrinsic short-text width while retaining the outer trailing anchor, maximum width, leading paragraph alignment and submitted two-line fold.

Native AppKit/SwiftUI raster fixtures at 380 points cover `hi`, progressive recognition and a wrapped request for both live and submitted presentation. The focused five-test native reading suite passed. Pixel assertions verify the fixed right edge for short requests, decreasing left origin as text grows, the 80-percent width bound and common leading edges after wrapping. The retained PNGs were visually inspected for short, longer and wrapped live text.

The full MVCIsland package suite executed 50 tests with zero failures and one opt-in compositor-capture skip (49 passed). `git diff --check` passed.

This is native fixture evidence, not a physical microphone transcription trial. Recording, recognition ownership, submission and notch animation are unchanged. The installed application has not been replaced: main contains subsequent speech changes and concurrent unfinished browser work, so deploying this older worktree wholesale would risk regression.
