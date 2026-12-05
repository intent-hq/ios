#!/usr/bin/env python3
"""Run the regression checks that cover the tooling files a change touches.

Usage:
  python3 scripts/tooling_checks.py [--base <ref>] [--list] [--all]
  python3 scripts/tooling_checks.py --verify-coverage

Without --all, compares the working tree with <base> (default origin/main)
and runs only the matching checks. --verify-coverage fails when a scripts/
self-test is not mapped, so the table cannot fall behind the scripts.
"""

from __future__ import annotations

import argparse
import fnmatch
import platform
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


@dataclass(frozen=True)
class Area:
    name: str
    paths: tuple[str, ...]
    checks: tuple[str, ...]
    macos_only: bool = False


AREAS: tuple[Area, ...] = (
    Area("Xcode wrapper", ("scripts/xcodebuild.sh",), ("scripts/test_xcodebuild.sh",)),
    Area("Mac commit test runner", ("scripts/run_commit_tests.sh",), ("scripts/test_run_commit_tests.sh",)),
    Area("Source-input generator", ("scripts/generate-test-inputs.sh", "scripts/test-source-inputs.xcfilelist"), ("scripts/test-generate-test-inputs.sh",)),
    Area(
        "Source lists",
        ("scripts/update-source-lists.sh", "scripts/source-lists.sh"),
        ("scripts/test-update-source-lists.sh", "scripts/test-check-swiftlint-inputs.sh", "scripts/test-generate-test-inputs.sh"),
    ),
    Area("CI simulator", ("scripts/ci_simulator.py", ".github/scripts/select-local-simulator.sh"), ("python3 scripts/test_ci_simulator.py",)),
    Area("UI test selection", ("scripts/ui_smoke_tests.py", "scripts/ui-smoke-tests.txt"), ("python3 scripts/test_ui_smoke_tests.py",)),
    Area("UI full-suite partitioning", ("scripts/ui_full_tests.py", "scripts/ui-full-test-durations.json"), ("python3 scripts/test_ui_full_tests.py",)),
    Area("macOS runner selection", (".github/scripts/select-macos-runner.sh",), ("python3 scripts/test_select_macos_runner.py",)),
    Area("Capture repetitions", (".github/scripts/select-fixture-capture-repetitions.sh",), ("python3 scripts/test_select_fixture_capture_repetitions.py",)),
    Area(
        "Evidence exporter",
        ("scripts/export_ui_evidence.py",),
        ("python3 scripts/test_export_ui_evidence.py", "scripts/test_run_commit_tests.sh"),
    ),
    Area(
        "SwiftLint wrapper and inputs",
        ("scripts/swiftlint.sh", "scripts/swiftlint-tools.sh", "scripts/swiftlint-xcode.sh", "scripts/check-swiftlint-inputs.sh", "scripts/swiftlint-xcode-inputs.xcfilelist"),
        ("scripts/test-swiftlint.sh", "scripts/test-check-swiftlint-inputs.sh"),
    ),
    Area("SwiftLint setup", ("scripts/setup-swiftlint.sh",), ("scripts/test-setup-swiftlint.sh", "scripts/test-swiftlint-prerequisites.sh")),
    Area("SwiftLint runtime", (".swiftlint.yml",), ("scripts/test-swiftlint-runtime.sh",)),
    Area("Xcode Cloud preparation", ("ci_scripts/*",), ("scripts/test-ci-post-clone.sh",)),
    Area(
        "Comment ratchet",
        ("scripts/comment_budget.py", "scripts/comment-budget.json"),
        ("python3 scripts/test_comment_budget.py", "python3 scripts/comment_budget.py check"),
    ),
    Area("Assign-only scan", ("scripts/periphery-assign-only.sh", "scripts/periphery-baseline.json"), ("scripts/test-periphery-assign-only.sh",)),
    Area(
        "UI attachment lifecycle",
        ("scripts/check_ui_attachment_lifecycle.py",),
        ("python3 scripts/check_ui_attachment_lifecycle.py", "python3 scripts/test_check_ui_attachment_lifecycle.py"),
    ),
    Area("Capture lifecycle verifier", ("scripts/verify_fixture_capture_lifecycle.py",), ("python3 scripts/test_fixture_capture_lifecycle.py",)),
    Area(
        "Protocol fixture versions",
        ("scripts/protocol_fixture_version.py", "IntentTests/Fixtures/*"),
        ("python3 scripts/test_protocol_fixture_version.py", "python3 scripts/protocol_fixture_version.py lint"),
    ),
    Area(
        "Repository text checks",
        ("scripts/adr_lint.py", "scripts/version_policy.py", "scripts/source_policy_tests.py", "scripts/tooling_checks.py", "scripts/isolation_check.py", "docs/adr/*", "Intent.xcodeproj/project.pbxproj", "*Info*.plist"),
        ("python3 scripts/test_repo_policies.py", "python3 scripts/adr_lint.py", "python3 scripts/version_policy.py", "python3 scripts/source_policy_tests.py", "python3 scripts/tooling_checks.py --verify-coverage", "python3 scripts/isolation_check.py"),
    ),
    Area("Agent command hook", (".claude/hooks/*", ".claude/settings.json"), ("python3 scripts/test_repo_policies.py",)),
    Area("Deferred row-provider boundary", ("scripts/fixtures/row-provider/*",), ("scripts/test-row-provider-isolation.sh",), macos_only=True),
    Area("WebKit overlay linkage", ("scripts/check-webkit-overlay-linkage.sh",), ("scripts/test-check-webkit-overlay-linkage.sh",), macos_only=True),
)


def matches(area: Area, path: str) -> bool:
    return any(path == pattern or fnmatch.fnmatch(path, pattern) for pattern in area.paths)


def changed_files(base: str) -> list[str]:
    def git(*args: str) -> list[str]:
        out = subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True, text=True).stdout
        return [line for line in out.splitlines() if line]

    merge_base = git("merge-base", base, "HEAD")[0]
    return sorted(set(git("diff", "--name-only", merge_base) + git("ls-files", "--others", "--exclude-standard")))


def selected(files: list[str]) -> list[Area]:
    return [area for area in AREAS if any(matches(area, f) for f in files) or any(f in c for f in files for c in area.checks)]


def verify_coverage() -> list[str]:
    commands = " ".join(c for area in AREAS for c in area.checks)
    tests = sorted(p for p in (ROOT / "scripts").iterdir() if p.suffix in {".py", ".sh"} and p.name.startswith(("test_", "test-")))
    problems = [f"scripts/{p.name} is not mapped in scripts/tooling_checks.py AREAS" for p in tests if f"scripts/{p.name}" not in commands]
    for area in AREAS:
        for check in area.checks:
            script = next((word for word in check.split() if word.startswith("scripts/")), None)
            if script and not (ROOT / script).exists():
                problems.append(f"{area.name}: {script} does not exist")
        for pattern in area.paths:
            if not any(ROOT.glob(pattern)):
                problems.append(f"{area.name}: path {pattern} matches nothing")
    return problems


def run(areas: list[Area], list_only: bool) -> int:
    failed: list[str] = []
    seen: set[str] = set()
    for area in areas:
        for check in area.checks:
            if check in seen:
                continue
            seen.add(check)
            if area.macos_only and platform.system() != "Darwin":
                print(f"skip (macOS only): {check}")
                continue
            print(f"{'would run' if list_only else 'run'}: {check}  [{area.name}]", flush=True)
            if not list_only and subprocess.run(check, shell=True, cwd=ROOT).returncode != 0:
                failed.append(check)
    for check in failed:
        print(f"error: {check} failed", file=sys.stderr)
    return 1 if failed else 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--base", default="origin/main")
    parser.add_argument("--list", action="store_true", help="print the checks without running them")
    parser.add_argument("--all", action="store_true", help="run every check")
    parser.add_argument("--verify-coverage", action="store_true")
    args = parser.parse_args()
    if args.verify_coverage:
        problems = verify_coverage()
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        return 1 if problems else 0
    areas = list(AREAS) if args.all else selected(changed_files(args.base))
    if not areas:
        print("No tooling files changed")
        return 0
    return run(areas, args.list)


if __name__ == "__main__":
    sys.exit(main())
