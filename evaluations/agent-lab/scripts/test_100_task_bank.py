#!/usr/bin/env python3
"""Static assertions for the 100-task catalog. No CUA, network, or private data."""
from collections import Counter
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
BANK = ROOT / "task-bank"
TASK_FILES = sorted(BANK.glob("TASK-*.md"))
assert len(TASK_FILES) == 100, f"expected 100 task cards, got {len(TASK_FILES)}"

needed_sections = {
    "## User-facing task", "## Starting state / setup",
    "## Independent success oracle", "## Targeted semantic / reliability stress",
    "## Boundaries, permissions and cleanup",
    "## Preparation needed for autonomous execution",
}
user_sections = {
    "## Exact target application or website",
    "## Goal-level UI sequence",
    "## Missing details and mandatory stop conditions",
}

def read_front(path: Path) -> tuple[dict[str, str], str]:
    raw = path.read_text(encoding="utf-8")
    assert raw.startswith("---\n") and "\n---\n" in raw[4:], path
    front, body = raw[4:].split("\n---\n", 1)
    fields = {}
    for line in front.splitlines():
        if ":" in line and not line.startswith(" "):
            k, v = line.split(":", 1)
            fields[k.strip()] = v.strip().strip('"')
    return fields, body

seen: set[str] = set()
titles: set[str] = set()
approved = []
categories = Counter()
for path in TASK_FILES:
    fields, body = read_front(path)
    tid = fields.get("task_id")
    title = fields.get("title")
    assert tid and tid == path.stem, f"id mismatch {path}"
    assert tid not in seen, f"duplicate ID: {tid}"
    assert title and title not in titles, f"duplicate title: {title}"
    seen.add(tid)
    titles.add(title)
    lane = fields.get("lane")
    assert lane in {"A", "B"}, f"missing lane: {path}"
    assert fields.get("approved") in {"true", "false"}, f"invalid approval: {path}"
    if fields.get("category") == "user_workflows":
        sections = set(re.findall(r"(?m)^## .+$", body))
        assert needed_sections.issubset(sections), f"incomplete user task {tid}"
        assert user_sections.issubset(sections), f"missing target/steps/stop for {tid}"
        if tid in {"TASK-003", "TASK-004", "TASK-010", "TASK-014"}:
            assert "https://chatgpt.com" in body, f"ChatGPT target missing: {tid}"
    if fields["approved"] == "true":
        approved.append(tid)
        assert tid in {"TASK-008", "TASK-011", "TASK-012", "TASK-FIXTURE-CLICK-A", "TASK-FIXTURE-CLICK-B"}, f"unsafe approved task: {tid}"
        if tid in {"TASK-008", "TASK-011", "TASK-012"}:
            assert fields["readiness"] == "ready_with_runtime_checks"
            assert fields["execution_mode"] in {"public_read_only", "sandbox_local"}
            assert "No personal" in body or "No deployment" in body
    else:
        assert fields.get("execution_mode") in {"fixture_required", "approval_required"}
        assert fields.get("readiness") in {"needs_fixture", "approval_required"}
        assert fields.get("side_effects") == "fixture_only"
        assert needed_sections.issubset(set(re.findall(r"(?m)^## .+$", body))), f"missing sections: {tid}"
        sections = re.split(r"(?m)^## [^\n]+\n", body)
        assert len(sections) >= 7 and all(len(s.strip()) >= 15 for s in sections[1:]), f"empty sections: {tid}"
        assert not re.search(r"(?i)(netflix\.com/watch/81424858\?trackId=|api_key\s*=|password\s*=)", body)
    categories[fields.get("category", "native_fixture")] += 1

assert len(approved) == 5 and set(approved) == {"TASK-008", "TASK-011", "TASK-012", "TASK-FIXTURE-CLICK-A", "TASK-FIXTURE-CLICK-B"}
assert len([tid for tid in seen if re.fullmatch(r"TASK-\d{3}", tid)]) == 98
assert categories["spreadsheets"] == 16
assert categories["user_workflows"] == 14
assert categories["mac_productivity"] == 12
catalog = (ROOT / "CATALOG.md").read_text(encoding="utf-8")
for tid in seen:
    assert f"task-bank/{tid}.md" in catalog, f"missing catalog entry: {tid}"
print(f"PASS: {len(seen)} unique complete scenarios, {len(approved)} approved candidates, {len(seen)-len(approved)} gated; {len(categories)} categories; catalog links complete")
