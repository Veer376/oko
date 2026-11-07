#!/usr/bin/env python3
"""Isolated smoke/contract tests for interaction-forensics report lifecycle."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

CLI = Path(__file__).with_name("report.py")


def command(root: Path, *args: str, ok: bool = True):
    result = subprocess.run(
        [sys.executable, str(CLI), "--root", str(root), *args],
        capture_output=True, text=True,
    )
    if ok:
        assert result.returncode == 0, (result.stdout, result.stderr)
    else:
        assert result.returncode != 0, (result.stdout, result.stderr)
    return result


with tempfile.TemporaryDirectory(prefix="interaction-forensics-test-") as temp:
    root = Path(temp)
    case = "RUN-20261107T183152-A-evidence"
    command(root, "init", "--interaction", case, "--run", "RUN-20261107T183152-A-evidence")
    case_dir = root / case
    report = case_dir / "report.md"
    findings = case_dir / "findings.json"
    first = report.read_bytes()
    assert case in first.decode()
    assert json.loads(findings.read_text())["linked_run_id"] == case

    # Initial scaffold isn't falsely described as a complete investigation.
    pending = command(root, "check", "--interaction", case, ok=False)
    assert '"status": "incomplete"' in pending.stdout

    # No overwriting completed analysis on re-initialization.
    report.write_text(report.read_text() + "\nSafely preserved reviewer note.\n")
    command(root, "init", "--interaction", case)
    assert "Safely preserved reviewer note." in report.read_text()
    assert json.loads(findings.read_text())["linked_run_id"] == case

    for category in ("semantic_alias", "efficiency_tokens"):
        command(
            root, "add-finding", "--interaction", case,
            "--category", category, "--confidence", "medium",
            "--evidence", "execution.md:E1",
            "--summary", f"Sanitized issue: {category}",
            "--proposal", "Compare documented current action against the candidate on a disposable fixture",
        )
    data = json.loads(findings.read_text())
    assert [f["id"] for f in data["findings"]] == ["IF-001", "IF-002"]
    assert all(f["regression"]["executed"] is False for f in data["findings"])
    assert all(f["measurement"]["observed"] is None for f in data["findings"])
    assert all(len(f["fingerprint"]) == 20 for f in data["findings"])
    assert data["review_status"] == "unreviewed"
    assert [f["action_status"] for f in data["findings"]] == ["new", "new"]
    assert "| IF-001 | semantic_alias | new |" in report.read_text()

    # Within an interaction, semantic-equivalent repeated findings must not
    # create duplicate implementation work.
    command(root, "add-finding", "--interaction", case, "--category", "semantic_alias",
            "--confidence", "medium", "--evidence", "other:E9",
            "--summary", "  SANITIZED  issue: SEMANTIC_ALIAS  ",
            "--proposal", "duplicate attempt", ok=False)
    assert len(json.loads(findings.read_text())["findings"]) == 2

    # Distinct processing state at report and finding granularity; updates
    # must also appear in the human-readable Markdown report.
    command(root, "set-review-status", "--interaction", case,
            "--status", "reviewed", "--note", "First-stage evidence reviewed")
    assert "**Review processing status:** reviewed" in report.read_text()
    command(root, "set-action-status", "--interaction", case,
            "--finding", "IF-001", "--status", "considered",
            "--note", "Read the proposal; not implemented")
    assert "| IF-001 | semantic_alias | considered |" in report.read_text()
    command(root, "set-action-status", "--interaction", case,
            "--finding", "IF-002", "--status", "implemented", ok=False)
    command(root, "set-action-status", "--interaction", case,
            "--finding", "IF-002", "--status", "implemented",
            "--reference", "tests/test_alias_implementation.py")
    assert "| IF-002 | efficiency_tokens | implemented |" in report.read_text()
    prior = json.loads(findings.read_text())
    assert len(prior["review_history"]) == 1
    assert len(prior["findings"][1]["action_history"]) == 1
    # Setting the same status twice is a no-op; do not duplicate history.
    command(root, "set-action-status", "--interaction", case,
            "--finding", "IF-002", "--status", "implemented")
    assert len(json.loads(findings.read_text())["findings"][1]["action_history"]) == 1
    filtered = json.loads(command(root, "list", "--action-status", "implemented").stdout)
    assert filtered["count"] == 1
    assert filtered["reports"][0]["matched_findings"] == ["IF-002"]
    summary = json.loads(command(root, "show", "--interaction", case).stdout)
    assert summary["review_status"] == "reviewed"
    assert [f["action_status"] for f in summary["findings"]] == ["considered", "implemented"]

    # A reopened report doesn't mark the other findings implemented.
    command(root, "set-review-status", "--interaction", case, "--status", "in_review")
    assert json.loads(findings.read_text())["findings"][0]["action_status"] == "considered"
    command(root, "set-action-status", "--interaction", case,
            "--finding", "IF-001", "--status", "dismissed", ok=False)
    command(root, "set-action-status", "--interaction", case,
            "--finding", "IF-001", "--status", "dismissed",
            "--note", "Evidence disproved the candidate alias")
    assert json.loads(command(root, "list", "--action-status", "new").stdout)["count"] == 0

    # Analyzing a second case must never change the first case.
    command(root, "init", "--interaction", "another-interaction")
    assert json.loads(findings.read_text())["interaction_id"] == case

    # An attempted traversal cannot write outside the review directory.
    command(root, "init", "--interaction", "../../private", ok=False)

    # Mark a completed evidence-qualified report and verify the same schema.
    updated = report.read_text().replace(
        "| E1 | Not collected | Unknown | Unknown |",
        "| E1 | execution.md line 19 | executor-authored | native receipt unavailable |",
    ).replace(
        "**Independent task verdict:** inconclusive until supported by an oracle.",
        "**Independent task verdict:** inconclusive; source evidence does not prove native delivery.",
    )
    report.write_text(updated)
    verified = command(root, "check", "--interaction", case)
    assert '"status": "complete"' in verified.stdout

    # Old case schemas can be upgraded without losing prior findings/notes.
    legacy = root / "legacy-case"
    legacy.mkdir()
    # Historical reports used a shorter Section 9 heading. Preserve the
    # original forensic analysis and upgrade only tracking metadata.
    legacy_report = report.read_text().replace(
        "## 9. Findings and ranked opportunities", "## 9. Findings")
    legacy_report = legacy_report.replace(
        "**Review processing status:** in_review\n", ""
    )
    start = legacy_report.index("<!-- FINDINGS_STATUS_TABLE_START -->")
    end = legacy_report.index("<!-- FINDINGS_STATUS_TABLE_END -->") + len(
        "<!-- FINDINGS_STATUS_TABLE_END -->")
    legacy_report = legacy_report[:start] + legacy_report[end:]
    legacy_report = legacy_report.replace(case, "legacy-case")
    (legacy / "report.md").write_text(legacy_report)
    legacy_data = json.loads(findings.read_text())
    legacy_data["interaction_id"] = "legacy-case"
    legacy_data.pop("review_status")
    legacy_data.pop("review_history")
    for f in legacy_data["findings"]:
        f.pop("action_status")
        f.pop("action_history")
    (legacy / "findings.json").write_text(json.dumps(legacy_data))
    command(root, "init", "--interaction", "legacy-case")
    migrated = json.loads((legacy / "findings.json").read_text())
    assert migrated["review_status"] == "unreviewed"
    assert len(migrated["findings"]) == 2
    assert all(f["action_status"] == "new" for f in migrated["findings"])
    assert all(f.get("fingerprint") for f in migrated["findings"])
    assert "Safely preserved reviewer note." in (legacy / "report.md").read_text()
    assert "<!-- FINDINGS_STATUS_TABLE_START -->" in (legacy / "report.md").read_text()
    assert "## 9. Findings\n" in (legacy / "report.md").read_text()
    command(root, "check", "--interaction", "legacy-case")

    # A finding cannot be certified as validated without executed test evidence.
    data = json.loads(findings.read_text())
    data["findings"][0]["status"] = "validated"
    findings.write_text(json.dumps(data))
    rejected = command(root, "check", "--interaction", case, ok=False)
    assert "validated/resolved without executed regression evidence" in rejected.stdout

print("PASS: idempotent cases, cross-case isolation, path rejection, append-only IDs, honest completeness and regression provenance")
