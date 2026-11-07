#!/usr/bin/env python3
"""Static regression: no idle/isolated Chrome preflight or 3-task whitelist."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
contract = (root / "CONTRACT.md").read_text()
executor = (root / "prompts" / "executor.md").read_text()
verifier = (root / "prompts" / "verifier.md").read_text()
execution_template = (root / "templates" / "execution.md").read_text()
queue = (root / "scripts" / "lab_queue.py").read_text()

assert "A separate isolated Chrome profile is optional, NOT mandatory" in contract
assert "DO NOT measure HID idle time as a gate" in executor
assert "Normal Chrome and active human Mac use are allowed" in execution_template
assert "Historical-policy guard" in verifier
assert "not independently authenticated merely because it is saved" in contract
assert "Evidence must outlive the agent's turn" in executor
assert "getAXState({max_elements:" in executor
assert "changed address-bar value alone is NOT a loaded page" in executor
assert "Every TASK-001 through TASK-100 can be selected" in executor
assert "read_field(task, \"approved\") == \"true\"" not in queue
assert "TASK-FIXTURE-CLICK" not in executor

cards = sorted((root / "task-bank").glob("TASK-[0-9][0-9][0-9].md"))
assert len(cards) == 100
for p in cards:
    txt = p.read_text()
    assert "approved: true" in txt
    assert "lane: both" in txt
    assert "normal Chrome" in txt or "Mac collaboratively" in txt

for label, text in [("executor", executor), ("execution template", execution_template)]:
    text = re.sub(r"(?i)\b(?:never|do not|don't|not)\s+require\b[^.!?\n]*", "", text)
    assert not re.search(
        r"(?i)\b(?:must|require|confirm)\s+(?:an?\s+)?idle\s+(?:Mac|desktop)"
        r"|\b(?:must|required to)\s+use\s+(?:an?\s+)?isolated\s+Chrome\s+profile",
        text,
    ), label

print("PASS: 100-task selection, collaborative Chrome policy, no old fixture/three-task gate")
