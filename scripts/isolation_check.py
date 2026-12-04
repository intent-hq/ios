#!/usr/bin/env python3
"""Flag nonisolated code that calls a same-file declaration left on the default MainActor.

The app target uses MainActor default isolation. A helper added beside a
`nonisolated` type without `nonisolated` stays MainActor-isolated, and a
synchronous call from the nonisolated type fails to compile. Linux agents
cannot compile Swift, so this catches the common case early.

Usage: python3 scripts/isolation_check.py [files...]   (default: all of Intent/)
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

from comment_budget import comment_spans  # noqa: E402

MODIFIERS = r"(?:(?:public|internal|private|fileprivate|final|indirect|static)\s+)*"
TOP = re.compile(
    rf"^(?:@\w+(?:\([^)]*\))?\s+)*{MODIFIERS}(?P<iso>nonisolated\s+)?{MODIFIERS}"
    r"(?P<kind>struct|enum|class|actor|extension|func|let|var)\s+(?P<name>[A-Za-z_][\w.]*)"
)
MAIN_ACTOR = re.compile(r"@MainActor\b")
BOUNDARY = re.compile(r"^(?:#Preview\b|#if\b|#endif\b|#else\b)")
MEMBER = re.compile(r"^    (?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|internal|private|fileprivate|static|mutating)\s+)*(?:func|var)\s+([a-z_]\w*)", re.M)


def strip_literals(source: str) -> str:
    chars = list(source)
    for start, end in comment_spans(source):
        for i in range(start, end):
            if chars[i] != "\n":
                chars[i] = " "
    text = "".join(chars)
    return re.sub(r'"(?:\\.|[^"\\\n])*"', '""', text)


def blocks(source: str) -> list[tuple[int, re.Match[str], str]]:
    lines = source.split("\n")
    starts = [(i, TOP.match(line)) for i, line in enumerate(lines) if TOP.match(line) or BOUNDARY.match(line)]
    result = []
    for index, (line_no, match) in enumerate(starts):
        end = starts[index + 1][0] if index + 1 < len(starts) else len(lines)
        if match:
            result.append((line_no + 1, match, "\n".join(lines[line_no:end])))
    return result


def isolated_index(paths: list[Path]) -> tuple[dict[str, str], dict[str, tuple[str, str]]]:
    types: dict[str, str] = {}
    members: dict[str, tuple[str, str]] = {}
    nonisolated_members: set[str] = set()
    for path in paths:
        source = strip_literals(path.read_text(encoding="utf-8"))
        rel = path.relative_to(ROOT).as_posix()
        for line, match, body in blocks(source):
            kind, name = match.group("kind"), match.group("name").split(".")[0]
            if kind == "extension":
                bucket = nonisolated_members if match.group("iso") else None
                for member in MEMBER.findall(body):
                    if bucket is None:
                        members.setdefault(member, (name, f"{rel}:{line}"))
                    else:
                        bucket.add(member)
            elif not match.group("iso") and kind not in ("actor", "let", "var"):
                types[name] = f"{rel}:{line}"
    for member in nonisolated_members:
        members.pop(member, None)
    return types, members


def problems_in(path: Path, types: dict[str, str], members: dict[str, tuple[str, str]]) -> list[str]:
    source = strip_literals(path.read_text(encoding="utf-8"))
    rel = path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else str(path)
    problems = []
    identifier = re.compile(r"(?<![\w.])([A-Za-z_]\w*)\b")
    for line, match, body in blocks(source):
        if not match.group("iso"):
            continue
        own = match.group("name").split(".")[0]
        reported: set[str] = set()
        for hit in identifier.finditer(body):
            name = hit.group(1)
            rest = body[hit.end():hit.end() + 80]
            if name in types and name != own and re.match(r"\s*(?:\(|\.\s*[a-z]\w*\s*\()", rest):
                where = types[name]
            elif (name in members and members[name][0] == own and not re.match(r"\s*:", rest)
                  and not re.search(rf"\b(?:let|var)\s+{name}\b|[(,]\s*(?:\w+\s+)?{name}\s*:|\b{name}\s+in\b", body)):
                where = members[name][1]
            else:
                continue
            before = body[max(0, hit.start() - 200):hit.start()]
            if name in reported or MAIN_ACTOR.search(before) or "await" in before[-12:]:
                continue
            reported.add(name)
            hit_line = line + body.count("\n", 0, hit.start())
            problems.append(
                f"{rel}:{hit_line}: nonisolated {match.group('kind')} {match.group('name')} uses {name} ({where}), "
                f"which has default MainActor isolation. Mark {name} nonisolated, or the build fails."
            )
    return problems


def main(argv: list[str]) -> int:
    everything = sorted((ROOT / "Intent").rglob("*.swift"))
    paths = [Path(a).resolve() for a in argv] or everything
    types, members = isolated_index(everything)
    problems = [p for path in paths if path.suffix == ".swift" and path.exists() for p in problems_in(path, types, members)]
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
