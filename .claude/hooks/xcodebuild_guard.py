#!/usr/bin/env python3
"""PreToolUse hook: block direct xcodebuild calls; scripts/xcodebuild.sh owns locks, simulators and retries."""

from __future__ import annotations

import json
import re
import shlex
import sys

READ_ONLY = {"-version", "-list", "-showsdks", "-showdestinations", "-help"}
SEPARATORS = re.compile(r"&&|\|\||[;|&\n()]|\$\(")
HEREDOC = re.compile(r"<<-?\s*(['\"]?)(\w+)\1[^\n]*\n.*?\n\s*\2\s*(?=\n|$)", re.S)


def without_heredoc_bodies(command: str) -> str:
    return HEREDOC.sub(lambda m: m.group(0).split("\n", 1)[0], command)


def offending(command: str) -> str | None:
    for segment in SEPARATORS.split(without_heredoc_bodies(command)):
        try:
            words = shlex.split(segment, posix=True)
        except ValueError:
            words = segment.split()
        while words and (re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", words[0]) or words[0] in {"env", "exec", "time", "nohup", "sudo"}):
            words = words[1:]
        if words[:2] == ["xcrun", "xcodebuild"]:
            words = words[1:]
        if not words or words[0].rsplit("/", 1)[-1] != "xcodebuild":
            continue
        if len(words) > 1 and set(words[1:]) <= READ_ONLY:
            continue
        return segment.strip()
    return None


def main() -> int:
    try:
        event = json.load(sys.stdin)
    except json.JSONDecodeError:
        return 0
    if event.get("tool_name") != "Bash":
        return 0
    found = offending(str(event.get("tool_input", {}).get("command", "")))
    if found is None:
        return 0
    print(
        f"Direct xcodebuild is blocked: {found!r}. Use scripts/xcodebuild.sh <subcommand> "
        "(build-ios, build-visionos, test-ios, test-ios-unit, build-for-testing, ...); "
        "`scripts/xcodebuild.sh` with no arguments lists them. Do not pass -sdk.",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    sys.exit(main())
