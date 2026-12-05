#!/usr/bin/env python3
"""Check that every target build configuration carries one app version pair.

App Store Connect rejects an upload whose app and extension versions differ,
and a version key in an Info.plist overrides the build setting silently.

Usage: python3 scripts/version_policy.py [--root <repo>]
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

KEYS = ("MARKETING_VERSION", "CURRENT_PROJECT_VERSION")
PLIST_KEYS = ("CFBundleShortVersionString", "CFBundleVersion")
CONFIG = re.compile(r"(\w+) /\* (\w+) \*/ = \{\s*isa = XCBuildConfiguration;\s*buildSettings = \{(.*?)\n\t\t\t\};", re.S)
PRODUCT = re.compile(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);")
MARKETING = re.compile(r"^\d+\.\d+(?:\.\d+)?$")


def check(root: Path) -> list[str]:
    project = (root / "Intent.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
    problems: list[str] = []
    values: dict[str, set[str]] = {key: set() for key in KEYS}
    targets = 0
    for _, name, settings in CONFIG.findall(project):
        product = PRODUCT.search(settings)
        if not product:
            continue
        targets += 1
        for key in KEYS:
            match = re.search(rf"\b{key} = ([^;]+);", settings)
            if not match:
                problems.append(f"{product.group(1)} ({name}) has no {key}")
                continue
            values[key].add(match.group(1).strip('"'))
    for key, found in values.items():
        if len(found) > 1:
            problems.append(f"{key} differs between target configurations: {sorted(found)}")
    for marketing in values["MARKETING_VERSION"]:
        if not MARKETING.match(marketing):
            problems.append(f"MARKETING_VERSION {marketing} is not N.N or N.N.N")
    for build in values["CURRENT_PROJECT_VERSION"]:
        if not build.isdigit():
            problems.append(f"CURRENT_PROJECT_VERSION {build} is not an integer")
    for plist in sorted(root.glob("**/Info*.plist")):
        if any(part in {".build", "build", "DerivedData"} for part in plist.parts):
            continue
        text = plist.read_text(encoding="utf-8", errors="replace")
        for key in PLIST_KEYS:
            if f"<key>{key}</key>" in text:
                problems.append(f"{plist.relative_to(root)} sets {key}; set it through the build setting instead")
    if targets == 0:
        problems.append("no target build configurations found in project.pbxproj")
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    problems = check(parser.parse_args().root)
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    if problems:
        return 1
    print("Version settings match across target configurations")
    return 0


if __name__ == "__main__":
    sys.exit(main())
