#!/usr/bin/env python3
"""Allowlist the unit tests that read packaged repository files (ADR 0214).

Reading source text is for repository-wide rules, security or privacy
boundaries, and wire fixtures. A test that asserts on one feature's source text
fails on renames, not regressions; test that feature's behavior instead.

Usage: python3 scripts/source_policy_tests.py [--root <repo>]
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

READER = re.compile(r"\bTest(?:Source|Bundle)Inputs\b")
HELPERS = {"TestSourceInputs.swift", "TestBundleInputs.swift", "TestBundleInputsTests.swift"}

ALLOWED: dict[str, str] = {
    "BackendKeychainFixtures.swift": "wire fixture",
    "BackendKeychainFixtureTests.swift": "wire fixture",
    "CopyContextMenuPassthroughPolicyTests.swift": "repository rule: transcript row buttons",
    "DiagnosticCoverageTests.swift": "privacy boundary: diagnostic events",
    "ExternalLinkTests.swift": "security boundary: external link opening",
    "FloatingComposerPolicyTests.swift": "repository rule: floating composer hosts",
    "InfoPlistSyncTests.swift": "build contract: Info.plist files",
    "InvitedSessionKeyTests.swift": "storage fixture",
    "LayoutPolicyTests.swift": "repository rule: GeometryReader ban",
    "ObjCCallbackIsolationTests.swift": "repository rule: ObjC callback isolation",
    "PlatformGuardAllowlistTests.swift": "repository rule: platform guards",
    "PrivacyManifestDriftTests.swift": "privacy boundary: privacy manifest",
    "StateFlagBudgetPolicyTests.swift": "repository rule: state flag budget",
    "SuggestedPromptsContractTests.swift": "wire fixture",
}


def check(root: Path) -> list[str]:
    readers = {
        path.name
        for path in (root / "IntentTests").rglob("*.swift")
        if path.name not in HELPERS and READER.search(path.read_text(encoding="utf-8", errors="replace"))
    }
    problems = [
        f"IntentTests/{name} reads packaged repository files. Assert on behavior instead; "
        "source scanning is only for repository-wide rules, security or privacy boundaries and "
        "wire fixtures (docs/adr/0214-source-policy-tests.md). If this is one, add it to ALLOWED in "
        "scripts/source_policy_tests.py with the reason."
        for name in sorted(readers - ALLOWED.keys())
    ]
    problems += [
        f"scripts/source_policy_tests.py: IntentTests/{name} no longer reads repository files; remove it from ALLOWED"
        for name in sorted(ALLOWED.keys() - readers)
    ]
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    problems = check(parser.parse_args().root)
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    if problems:
        return 1
    print(f"{len(ALLOWED)} source-reading tests match the allowlist")
    return 0


if __name__ == "__main__":
    sys.exit(main())
