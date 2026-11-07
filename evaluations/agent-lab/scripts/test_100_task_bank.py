#!/usr/bin/env python3
"""Validate the real 100-task numbered bank, not obsolete fixture smoke tests."""
from collections import Counter
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
BANK = ROOT / "task-bank"
NUMBERED = sorted(BANK.glob("TASK-[0-9][0-9][0-9].md"))
EXPECTED = {f"TASK-{i:03d}" for i in range(1, 101)}
assert {p.stem for p in NUMBERED} == EXPECTED, "Numbered TASK-001..100 has gaps"
assert len(NUMBERED) == 100
required = (
    "## User-facing task", "## Starting state / setup",
    "## Independent success oracle", "## Targeted semantic / reliability stress",
    "## Boundaries, permissions and cleanup",
    "## Preparation needed for autonomous execution",
)
titles = set()
categories = Counter()
for card in NUMBERED:
    text = card.read_text(encoding="utf-8")
    assert text.startswith("---\n") and "\n---\n" in text[4:]
    front, body = text[4:].split("\n---\n", 1)
    fields = dict(line.split(": ", 1) for line in front.splitlines() if ": " in line)
    assert fields.get("task_id") == card.stem
    assert fields.get("lane") == "both", f"Unexpected lane-specific exclusion: {card.stem}"
    assert fields.get("approved") == "true", f"Stale approval gate: {card.stem}"
    assert fields.get("execution_mode") in {"public_read_only", "sandbox_local", "fixture_required", "approval_required"}
    title = fields["title"]
    assert title not in titles, f"Duplicate objective: {card.stem}"
    titles.add(title)
    for heading in required:
        assert heading in body, f"{card.stem}: missing {heading}"
        section = body.split(heading, 1)[1].split("\n## ", 1)[0].strip()
        assert len(section) >= 15, f"{card.stem}: empty {heading}"
    assert "This task is eligible for selection in the 100-task queue." in body
    assert "Not runnable unattended until" not in body
    assert "NOT authorized for unattended live-account execution" not in body
    if fields["category"] == "user_workflows":
        for heading in ("## Exact target application or website", "## Goal-level UI sequence",
                        "## Missing details and mandatory stop conditions"):
            assert heading in body, f"{card.stem}: missing user flow detail {heading}"
        if card.stem in {"TASK-003", "TASK-004", "TASK-010", "TASK-014"}:
            assert "https://chatgpt.com" in body
    assert not re.search(r"(?i)(netflix\.com/watch/81424858\?trackId=|api_key\s*=|password\s*=)", body)
    categories[fields["category"]] += 1

fixtures = list(BANK.glob("TASK-FIXTURE-CLICK-*.md"))
assert len(fixtures) == 2
assert all("approved: false" in p.read_text() for p in fixtures)
assert categories["user_workflows"] == 14
assert categories["spreadsheets"] == 16
assert categories["mac_productivity"] == 14
catalog = (ROOT / "CATALOG.md").read_text()
for tid in EXPECTED:
    assert f"task-bank/{tid}.md" in catalog, tid
assert "TASK-001 through TASK-100" in catalog
assert "| [TASK-FIXTURE" not in catalog, "Legacy fixtures listed as benchmark tasks"
assert "All 100 numbered tasks enter the once-only queue" in catalog
print("PASS: 100 complete numbered workflows, both lanes, no artificial gate; 2 legacy fixtures excluded")
