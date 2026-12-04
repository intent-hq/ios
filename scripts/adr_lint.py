#!/usr/bin/env python3
"""Check docs/adr against the tree: index rows, links, named paths and types.

Usage: python3 scripts/adr_lint.py [--root <repo>]
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

RECORD = re.compile(r"^(\d{4})-[a-z0-9-]+\.md$")
INDEX_ROW = re.compile(r"^\| \[(\d{4})\]\((\d{4}-[a-z0-9-]+\.md)\) \| (.+?) \|$")
TITLE = re.compile(r"^# ADR-(\d{4}): (.+)$")
LINK = re.compile(r"\]\(((?!https?:|intent:|#|mailto:)[^)\s#]+)(?:#[^)]*)?\)")
SOURCE_PATH = re.compile(r"`((?:Intent|IntentTests|IntentUITests|TailcatKit|scripts)/[\w./+-]+\.(?:swift|py|sh|json|yml|go|plist|xcfilelist))`")
APPLIES_TYPE = re.compile(r"`([A-Z][A-Za-z0-9_]+)`")
STATUSES = ("Accepted", "Superseded by ADR-")


def swift_type_names(root: Path) -> set[str]:
    declaration = re.compile(r"\b(?:class|struct|enum|protocol|actor|typealias|extension)\s+([A-Z][A-Za-z0-9_]*)")
    names: set[str] = set()
    for folder in ("Intent", "IntentTests", "IntentUITests"):
        for path in (root / folder).rglob("*.swift"):
            names.update(declaration.findall(path.read_text(encoding="utf-8", errors="replace")))
            names.add(path.stem.split("+")[0])
    return names


def lint(root: Path) -> list[str]:
    adr = root / "docs" / "adr"
    problems: list[str] = []
    records = {m.group(1): p for p in sorted(adr.iterdir()) if (m := RECORD.match(p.name))}
    index_text = (adr / "README.md").read_text(encoding="utf-8")
    indexed: dict[str, tuple[str, str]] = {}
    for line in index_text.splitlines():
        if m := INDEX_ROW.match(line):
            number, file_name, title = m.groups()
            if number in indexed:
                problems.append(f"docs/adr/README.md: ADR {number} is listed twice")
            indexed[number] = (file_name, title)

    for number, path in records.items():
        if number not in indexed:
            problems.append(f"docs/adr/README.md: {path.name} is missing from the index")
    for number, (file_name, title) in indexed.items():
        path = records.get(number)
        if path is None or path.name != file_name:
            problems.append(f"docs/adr/README.md: ADR {number} links {file_name}, which does not exist")
            continue
        heading = path.read_text(encoding="utf-8").splitlines()[0]
        m = TITLE.match(heading)
        if not m or m.group(1) != number:
            problems.append(f"docs/adr/{path.name}: first line must be '# ADR-{number}: <title>'")
        elif m.group(2) != title:
            problems.append(f"docs/adr/README.md: ADR {number} title '{title}' differs from the record '{m.group(2)}'")

    types = swift_type_names(root)
    for path in [adr / "README.md", *records.values()]:
        text = path.read_text(encoding="utf-8")
        rel = path.relative_to(root)
        for target in LINK.findall(text):
            if not (path.parent / target).resolve().exists():
                problems.append(f"{rel}: link target {target} does not exist")
        if path.name == "README.md":
            continue
        superseded = "Superseded by ADR-" in text
        status = next((line for line in text.splitlines() if line.startswith("- Status: ")), "")
        if not status.removeprefix("- Status: ").startswith(STATUSES):
            problems.append(f"{rel}: needs '- Status: Accepted' or '- Status: Superseded by ADR-NNNN'")
        if superseded:
            continue
        for source in SOURCE_PATH.findall(text):
            if not (root / source).exists():
                problems.append(f"{rel}: names {source}, which does not exist")
        applies = next((line for line in text.splitlines() if line.startswith("- Applies to: ")), "")
        for name in APPLIES_TYPE.findall(applies):
            if name not in types:
                problems.append(f"{rel}: Applies to names type {name}, which is not declared in Swift sources")
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    args = parser.parse_args()
    problems = lint(args.root)
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    if problems:
        print(
            f"{len(problems)} ADR problem(s). Update the record in the same change as the code, "
            "or mark it '- Status: Superseded by ADR-NNNN'.",
            file=sys.stderr,
        )
        return 1
    print(f"docs/adr: {len(list((args.root / 'docs' / 'adr').glob('[0-9]*.md')))} records match the tree")
    return 0


if __name__ == "__main__":
    sys.exit(main())
