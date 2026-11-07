#!/usr/bin/env python3
"""Create and append to task-scoped interaction reviews; never read raw traces."""
from __future__ import annotations

import argparse
from contextlib import contextmanager
from datetime import datetime, timezone
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile

PROJECT = Path(__file__).resolve().parents[4]
SKILL = Path(__file__).resolve().parents[1]
DEFAULT_ROOT = PROJECT / "evaluations" / "interaction-reviews"
ID_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,127}\Z")
CATEGORIES = {
    "intent_semantics", "semantic_alias", "tool_contract", "runtime_ipc",
    "native_delivery", "target_focus_ax", "observation_strategy",
    "recovery_goal_stop", "efficiency_latency", "efficiency_tokens",
    "safety_privacy", "evidence_gap",
}
CONFIDENCES = {"low", "medium", "high"}
STATUSES = {"proposed", "validated", "resolved", "rejected"}
REVIEW_STATUSES = {"unreviewed", "in_review", "reviewed"}
ACTION_STATUSES = {"new", "considered", "accepted", "implemented", "dismissed"}
OPEN_ACTIONS = {"new", "considered", "accepted"}
TABLE_START = "<!-- FINDINGS_STATUS_TABLE_START -->"
TABLE_END = "<!-- FINDINGS_STATUS_TABLE_END -->"
SECTIONS = (
    "## 1. Original objective", "## 2. Evidence inventory",
    "## 3. Ordered action timeline", "## 4. Causal analysis",
    "## 5. Semantic and API", "## 6. AX versus screenshot",
    "## 7. Efficiency", "## 8. Other dimensions",
    "## 9. Findings", "## 10. Minimum", "## 11. Conclusion",
    "## Revision history",
)


def timestamp() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def safe_id(value: str) -> str:
    if not ID_RE.fullmatch(value):
        raise ValueError("Interaction/run ID must be a short alphanumeric, underscore or hyphen identifier")
    return value


def atomic_json(path: Path, data: dict) -> None:
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=path.parent,
                                     prefix=".findings-", delete=False) as output:
        temp = Path(output.name)
        try:
            json.dump(data, output, indent=2, ensure_ascii=False)
            output.write("\n")
            output.flush()
            os.fsync(output.fileno())
        except Exception:
            temp.unlink(missing_ok=True)
            raise
    os.replace(temp, path)


def atomic_text(path: Path, body: str) -> None:
    """Replace only a script-owned Markdown document, without a partial write."""
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=path.parent,
                                     prefix=".review-", delete=False) as output:
        temporary = Path(output.name)
        try:
            output.write(body)
            output.flush()
            os.fsync(output.fileno())
        except Exception:
            temporary.unlink(missing_ok=True)
            raise
    os.replace(temporary, path)


def normalized_summary(summary: str) -> str:
    return " ".join(summary.casefold().split())


def finding_fingerprint(category: str, summary: str) -> str:
    """Textual duplicate hint; not proof that two causal issues are identical."""
    canonical = f"{category}:{normalized_summary(summary)}"
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()[:20]


@contextmanager
def case_lock(root: Path, interaction: str, *, write: bool):
    """Serialize competing first-stage agents touching the same case."""
    base = root / safe_id(interaction)
    if write:
        base.mkdir(parents=True, exist_ok=True)
    if not base.is_dir():
        raise ValueError("Interaction case does not exist")
    with (base / ".case.lock").open("a+") as handle:
        fcntl.flock(handle.fileno(), fcntl.LOCK_EX if write else fcntl.LOCK_SH)
        try:
            yield
        finally:
            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)


def migrate_data(data: dict) -> bool:
    """Upgrade previously created findings without assuming they were considered."""
    changed = False
    if "review_status" not in data:
        data["review_status"] = "unreviewed"
        changed = True
    if "review_history" not in data:
        data["review_history"] = []
        changed = True
    for finding in data["findings"]:
        if "action_status" not in finding:
            finding["action_status"] = "new"
            changed = True
        if "action_history" not in finding:
            finding["action_history"] = []
            changed = True
        if "fingerprint" not in finding:
            finding["fingerprint"] = finding_fingerprint(
                finding.get("category", ""), finding.get("summary", ""))
            changed = True
    return changed


def render_report_tracking(body: str, data: dict) -> str:
    """Update only a clearly defined status line and script-owned table."""
    status_line = f"**Review processing status:** {data['review_status']}"
    if re.search(r"(?m)^\*\*Review processing status:\*\* .+$", body):
        body = re.sub(r"(?m)^\*\*Review processing status:\*\* .+$",
                      lambda _: status_line, body, count=1)
    else:
        anchor = "**Review state:**"
        match = re.search(r"(?m)^\*\*Review state:\*\* .+$", body)
        if not match:
            raise ValueError("Cannot update report status: missing review-state field")
        body = body[:match.end()] + "\n" + status_line + body[match.end():]
    rows = [
        TABLE_START,
        "| Finding | Category | Action status | Summary |",
        "| --- | --- | --- | --- |",
    ]
    for item in data["findings"]:
        summary = " ".join(str(item.get("summary", "")).split())
        summary = summary.replace("|", "\\|").replace("<", "&lt;")
        rows.append(f"| {item['id']} | {item['category']} | {item['action_status']} | {summary} |")
    if not data["findings"]:
        rows.append("| — | — | — | No findings recorded yet |")
    rows.append(TABLE_END)
    table = "\n".join(rows)
    if TABLE_START in body or TABLE_END in body:
        if body.count(TABLE_START) != 1 or body.count(TABLE_END) != 1:
            raise ValueError("Malformed report status table markers")
        body = re.sub(re.escape(TABLE_START) + r"[\s\S]*?" + re.escape(TABLE_END),
                      lambda _: table, body, count=1)
    else:
        heading = re.search(r"(?m)^## 9\. Findings[^\n]*$", body)
        if not heading:
            raise ValueError("Cannot update report findings: missing section heading")
        body = body[:heading.end()] + "\n\n" + table + body[heading.end():]
    return body


def save_tracking(root: Path, interaction: str, data: dict) -> None:
    """Persist status changes to JSON and the matching report.md."""
    _, report, findings = paths(root, interaction)
    updated_report = render_report_tracking(report.read_text(encoding="utf-8"), data)
    data["updated_at"] = timestamp()
    atomic_json(findings, data)
    atomic_text(report, updated_report)


def paths(root: Path, interaction: str) -> tuple[Path, Path, Path]:
    base = root / safe_id(interaction)
    return base, base / "report.md", base / "findings.json"


def init(root: Path, interaction: str, run_id: str | None) -> None:
    base, report, findings = paths(root, interaction)
    if run_id:
        safe_id(run_id)
    base.mkdir(parents=True, exist_ok=True)
    created = timestamp()
    if not report.exists():
        original = (SKILL / "templates" / "report.md").read_text(encoding="utf-8")
        text = (original.replace("__INTERACTION_ID__", interaction)
                .replace("__RUN_ID__", run_id or "not linked")
                .replace("__CREATED_AT__", created))
        try:
            with report.open("x", encoding="utf-8") as dest:
                dest.write(text)
        except FileExistsError:
            pass
    if not findings.exists():
        data = {
            "schema_version": 1,
            "interaction_id": interaction,
            "linked_run_id": run_id,
            "created_at": created,
            "updated_at": created,
            "review_status": "unreviewed",
            "review_history": [],
            "findings": [],
        }
        try:
            with findings.open("x", encoding="utf-8") as dest:
                json.dump(data, dest, indent=2)
                dest.write("\n")
        except FileExistsError:
            pass
    _, data = load(root, interaction)
    changed = migrate_data(data)
    existing = report.read_text(encoding="utf-8")
    updated = render_report_tracking(existing, data)
    if changed or updated != existing:
        save_tracking(root, interaction, data)
    print(json.dumps({"status": "ready", "report": str(report),
                      "findings": str(findings), "review_status": data["review_status"]},
                     sort_keys=True))


def load(root: Path, interaction: str) -> tuple[Path, dict]:
    _, report, findings = paths(root, interaction)
    if not report.is_file() or not findings.is_file():
        raise ValueError("Case not initialized; run 'init' first")
    data = json.loads(findings.read_text(encoding="utf-8"))
    if data.get("schema_version") != 1 or data.get("interaction_id") != interaction:
        raise ValueError("Findings case ID/schema mismatch")
    if not isinstance(data.get("findings"), list):
        raise ValueError("Findings must be a list")
    migrate_data(data)
    return report, data


def add_finding(root: Path, args: argparse.Namespace) -> None:
    _, data = load(root, args.interaction)
    found = data["findings"]
    for current in found:
        if (current.get("category") == args.category
                and normalized_summary(current.get("summary", "")) == normalized_summary(args.summary)):
            raise ValueError(f"Duplicate finding in this interaction: {current['id']}")
    existing = [int(row["id"][3:]) for row in found
                if isinstance(row, dict) and re.fullmatch(r"IF-\d{3,}", row.get("id", ""))]
    next_id = f"IF-{max(existing, default=0) + 1:03d}"
    new = {
        "id": next_id,
        "category": args.category,
        "status": "proposed",
        "action_status": "new",
        "action_history": [],
        "fingerprint": finding_fingerprint(args.category, args.summary),
        "confidence": args.confidence,
        "summary": args.summary,
        "evidence_refs": [args.evidence],
        "competing_explanations": [],
        "proposal": args.proposal,
        "measurement": {"observed": None, "estimated_savings": None},
        "regression": {"specification": None, "executed": False, "result": None},
        "created_at": timestamp(),
    }
    found.append(new)
    _, _, path = paths(root, args.interaction)
    save_tracking(root, args.interaction, data)
    print(json.dumps({"status": "recorded", "finding_id": next_id, "file": str(path)}))


def set_review_status(root: Path, args: argparse.Namespace) -> None:
    _, data = load(root, args.interaction)
    previous = data["review_status"]
    if previous != args.status:
        data["review_status"] = args.status
        data["review_history"].append({
            "from": previous, "to": args.status,
            "timestamp": timestamp(), "note": args.note or None,
        })
        save_tracking(root, args.interaction, data)
    print(json.dumps({"interaction_id": args.interaction, "review_status": args.status,
                      "changed": previous != args.status}))


def set_action_status(root: Path, args: argparse.Namespace) -> None:
    _, data = load(root, args.interaction)
    found = next((f for f in data["findings"] if f.get("id") == args.finding), None)
    if not found:
        raise ValueError(f"Finding does not exist: {args.finding}")
    previous = found["action_status"]
    if previous != args.status:
        if args.status == "implemented" and not args.reference:
            raise ValueError("Implemented findings require --reference (code change, test or issue)")
        if args.status == "dismissed" and not args.note:
            raise ValueError("Dismissed findings require --note explaining the decision")
        found["action_status"] = args.status
        found["action_history"].append({
            "from": previous, "to": args.status,
            "timestamp": timestamp(),
            "reference": args.reference or None,
            "note": args.note or None,
        })
        save_tracking(root, args.interaction, data)
    print(json.dumps({"interaction_id": args.interaction, "finding_id": args.finding,
                      "action_status": args.status, "changed": previous != args.status}))


def show(root: Path, interaction: str) -> None:
    report, data = load(root, interaction)
    print(json.dumps({
        "interaction_id": interaction, "review_status": data["review_status"],
        "report": str(report), "findings": [
            {"id": f["id"], "category": f["category"],
             "action_status": f["action_status"], "status": f["status"]}
            for f in data["findings"]
        ],
    }, indent=2))


def list_reports(root: Path, args: argparse.Namespace) -> None:
    result = []
    if root.is_dir():
        for case in sorted(root.iterdir()):
            if not case.is_dir() or not ID_RE.fullmatch(case.name):
                continue
            if not (case / "findings.json").is_file() or not (case / "report.md").is_file():
                continue
            _, data = load(root, case.name)
            if args.review_status and data["review_status"] != args.review_status:
                continue
            selected = [f for f in data["findings"]
                        if not args.action_status or f["action_status"] == args.action_status]
            if args.action_status and not selected:
                continue
            result.append({
                "interaction_id": case.name,
                "review_status": data["review_status"],
                "total_findings": len(data["findings"]),
                "open_findings": sum(f["action_status"] in OPEN_ACTIONS for f in data["findings"]),
                "matched_findings": [f["id"] for f in selected],
                "report": str(case / "report.md"),
            })
    print(json.dumps({"count": len(result), "reports": result}, indent=2))


def check(root: Path, interaction: str) -> None:
    report, data = load(root, interaction)
    body = report.read_text(encoding="utf-8")
    problems = [f"missing report section: {part}" for part in SECTIONS if part not in body]
    if data["review_status"] not in REVIEW_STATUSES:
        problems.append("Invalid report review status")
    if f"**Review processing status:** {data['review_status']}" not in body:
        problems.append("Review status in report.md is out of sync with findings.json")
    if TABLE_START not in body or TABLE_END not in body:
        problems.append("Findings status table missing from report.md")
    if "| E1 | Not collected" in body:
        problems.append("Evidence inventory still contains its unfilled template")
    if "inconclusive until supported by an oracle" in body:
        problems.append("Replace template verdict with an evidence-qualified actual verdict")
    ids: set[str] = set()
    for finding in data["findings"]:
        if not isinstance(finding, dict):
            problems.append("Non-object finding")
            continue
        identifier = finding.get("id", "")
        if identifier in ids or not re.fullmatch(r"IF-\d{3,}", identifier):
            problems.append(f"duplicate/invalid finding ID: {identifier}")
        ids.add(identifier)
        if finding.get("category") not in CATEGORIES:
            problems.append(f"{identifier}: invalid category")
        if finding.get("status") not in STATUSES:
            problems.append(f"{identifier}: invalid status")
        if finding.get("action_status") not in ACTION_STATUSES:
            problems.append(f"{identifier}: invalid action status")
        if not isinstance(finding.get("action_history"), list):
            problems.append(f"{identifier}: action history not a list")
        if f"| {identifier} | {finding.get('category')} | {finding.get('action_status')} |" not in body:
            problems.append(f"{identifier}: report.md action-status table out of sync")
        if finding.get("confidence") not in CONFIDENCES:
            problems.append(f"{identifier}: invalid confidence")
        if not finding.get("evidence_refs") or not finding.get("summary"):
            problems.append(f"{identifier}: missing evidence or summary")
        if finding.get("status") in {"validated", "resolved"}:
            regression = finding.get("regression", {})
            if not regression.get("executed") or not regression.get("result"):
                problems.append(f"{identifier}: validated/resolved without executed regression evidence")
    print(json.dumps({"status": "complete" if not problems else "incomplete",
                      "interaction_id": interaction, "findings": len(ids),
                      "problems": problems}, indent=2))
    if problems:
        raise SystemExit(1)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=DEFAULT_ROOT,
                        help="Case root (for isolated tests; defaults to project review directory)")
    commands = parser.add_subparsers(dest="command", required=True)
    first = commands.add_parser("init", help="Idempotently initialize an interaction review")
    first.add_argument("--interaction", required=True)
    first.add_argument("--run", dest="run_id")
    add = commands.add_parser("add-finding", help="Append one provenance-linked finding")
    add.add_argument("--interaction", required=True)
    add.add_argument("--category", required=True, choices=sorted(CATEGORIES))
    add.add_argument("--confidence", required=True, choices=sorted(CONFIDENCES))
    add.add_argument("--evidence", required=True)
    add.add_argument("--summary", required=True)
    add.add_argument("--proposal", required=True)
    change_review = commands.add_parser("set-review-status", help="Mark an entire report as unreviewed/in review/reviewed")
    change_review.add_argument("--interaction", required=True)
    change_review.add_argument("--status", choices=sorted(REVIEW_STATUSES), required=True)
    change_review.add_argument("--note")
    change_action = commands.add_parser("set-action-status", help="Mark a specific finding as considered, implemented, etc.")
    change_action.add_argument("--interaction", required=True)
    change_action.add_argument("--finding", required=True)
    change_action.add_argument("--status", choices=sorted(ACTION_STATUSES), required=True)
    change_action.add_argument("--reference", help="Implementation or issue reference; required for implemented")
    change_action.add_argument("--note", help="Decision rationale; required for dismissed")
    listing = commands.add_parser("list", help="Get report inventory, optionally filtered by review/finding state")
    listing.add_argument("--review-status", choices=sorted(REVIEW_STATUSES))
    listing.add_argument("--action-status", choices=sorted(ACTION_STATUSES))
    detail = commands.add_parser("show", help="Show statuses for one interaction without raw private evidence")
    detail.add_argument("--interaction", required=True)
    last = commands.add_parser("check", help="Validate case structure and report completeness")
    last.add_argument("--interaction", required=True)
    args = parser.parse_args()
    if hasattr(args, "interaction"):
        safe_id(args.interaction)
    if args.command == "list":
        list_reports(args.root, args)
    else:
        write = args.command in {"init", "add-finding", "set-review-status", "set-action-status"}
        with case_lock(args.root, args.interaction, write=write):
            if args.command == "init":
                init(args.root, args.interaction, args.run_id)
            elif args.command == "add-finding":
                add_finding(args.root, args)
            elif args.command == "set-review-status":
                set_review_status(args.root, args)
            elif args.command == "set-action-status":
                set_action_status(args.root, args)
            elif args.command == "show":
                show(args.root, args.interaction)
            elif args.command == "check":
                check(args.root, args.interaction)


if __name__ == "__main__":
    main()
