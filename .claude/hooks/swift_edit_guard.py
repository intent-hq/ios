#!/usr/bin/env python3
"""PostToolUse hook: after a Swift edit, report new comments and stale source lists back to the agent."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

from comment_budget import classify, load_baseline  # noqa: E402

EDIT_TOOLS = {"Edit", "Write", "MultiEdit"}


def comment_problem(path: Path) -> str | None:
    rel = path.relative_to(ROOT).as_posix()
    lines = [line for line in classify(path.read_text(encoding="utf-8")) if line.counted]
    budget = load_baseline(ROOT).get(rel, 0)
    if len(lines) <= budget:
        return None
    shown = ", ".join(str(line.number) for line in lines[:8])
    return (
        f"{rel} has {len(lines)} comment lines (budget {budget}; lines {shown}). Swift code has no comments "
        "(docs/adr/0001): name the code so it explains itself, record a non-obvious decision in docs/adr/, "
        "and delete the comments. `python3 scripts/comment_budget.py strip <file>` removes them."
    )


def isolation_problem(path: Path) -> str | None:
    if not path.relative_to(ROOT).as_posix().startswith("Intent/"):
        return None
    result = subprocess.run([sys.executable, str(ROOT / "scripts/isolation_check.py"), str(path)], cwd=ROOT, capture_output=True, text=True)
    return result.stderr.strip() or None


def source_list_problem() -> str | None:
    result = subprocess.run([str(ROOT / "scripts/check-swiftlint-inputs.sh")], cwd=ROOT, capture_output=True, text=True)
    if result.returncode == 0:
        return None
    return "Swift files were added, moved or deleted: run scripts/update-source-lists.sh to regenerate both Xcode input lists."


def main() -> int:
    try:
        event = json.load(sys.stdin)
    except json.JSONDecodeError:
        return 0
    if event.get("tool_name") not in EDIT_TOOLS:
        return 0
    raw = (event.get("tool_input") or {}).get("file_path") or ""
    path = Path(raw) if Path(raw).is_absolute() else ROOT / raw
    try:
        path = path.resolve()
        path.relative_to(ROOT)
    except (OSError, ValueError):
        return 0
    if path.suffix != ".swift" or not path.exists():
        return 0
    problems = [p for p in (comment_problem(path), isolation_problem(path), source_list_problem()) if p]
    if not problems:
        return 0
    print("\n".join(problems), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
