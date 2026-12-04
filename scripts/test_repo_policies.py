#!/usr/bin/env python3
"""Mutation tests for the repository text checks and the agent xcodebuild hook."""

from __future__ import annotations

import importlib.util
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

import adr_lint  # noqa: E402
import source_policy_tests  # noqa: E402
import tooling_checks  # noqa: E402
import version_policy  # noqa: E402

HOOK = ROOT / ".claude" / "hooks" / "xcodebuild_guard.py"


def load_hook():
    spec = importlib.util.spec_from_file_location("xcodebuild_guard", HOOK)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class Sandbox(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)

    def copy(self, *relative: str) -> None:
        for rel in relative:
            source = ROOT / rel
            target = self.tmp / rel
            if source.is_dir():
                shutil.copytree(source, target)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, target)

    def edit(self, rel: str, old: str, new: str, count: int = 1) -> None:
        path = self.tmp / rel
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text)
        path.write_text(text.replace(old, new, count), encoding="utf-8")


class VersionPolicyTests(Sandbox):
    def setUp(self):
        super().setUp()
        self.copy("Intent.xcodeproj/project.pbxproj", "Intent/Info.plist", "Info-visionOS.plist", "Intent/LiveActivity/Widget/Info.plist")

    def test_repository_passes(self):
        self.assertEqual(version_policy.check(self.tmp), [])

    def test_extension_marketing_version_drift_fails(self):
        project = (self.tmp / "Intent.xcodeproj/project.pbxproj").read_text()
        last = project.rindex("MARKETING_VERSION = ")
        end = project.index(";", last)
        (self.tmp / "Intent.xcodeproj/project.pbxproj").write_text(project[:last] + "MARKETING_VERSION = 9.9.9" + project[end:])
        self.assertTrue(any("MARKETING_VERSION differs" in p for p in version_policy.check(self.tmp)))

    def test_missing_build_number_fails(self):
        self.edit("Intent.xcodeproj/project.pbxproj", "CURRENT_PROJECT_VERSION = 1;", "")
        self.assertTrue(any("has no CURRENT_PROJECT_VERSION" in p for p in version_policy.check(self.tmp)))

    def test_non_integer_build_number_fails(self):
        project = self.tmp / "Intent.xcodeproj/project.pbxproj"
        project.write_text(project.read_text().replace("CURRENT_PROJECT_VERSION = 1;", "CURRENT_PROJECT_VERSION = 1.2;"))
        self.assertTrue(any("is not an integer" in p for p in version_policy.check(self.tmp)))

    def test_version_key_in_plist_fails(self):
        self.edit("Intent/LiveActivity/Widget/Info.plist", "<dict>", "<dict>\n\t<key>CFBundleVersion</key>\n\t<string>7</string>")
        self.assertTrue(any("sets CFBundleVersion" in p for p in version_policy.check(self.tmp)))


class SourcePolicyTests(Sandbox):
    def setUp(self):
        super().setUp()
        self.copy("IntentTests")

    def test_repository_passes(self):
        self.assertEqual(source_policy_tests.check(self.tmp), [])

    def test_new_feature_test_reading_sources_fails(self):
        (self.tmp / "IntentTests/ComposerLabelTests.swift").write_text(
            'let source = try String(contentsOf: TestSourceInputs.url(for: "Intent/Views/Composer.swift"))\n'
        )
        problems = source_policy_tests.check(self.tmp)
        self.assertEqual(len(problems), 1)
        self.assertIn("ComposerLabelTests.swift", problems[0])

    def test_stale_allowlist_entry_fails(self):
        path = self.tmp / "IntentTests/LayoutPolicyTests.swift"
        path.write_text(path.read_text().replace("TestSourceInputs", "Elsewhere").replace("TestBundleInputs", "Elsewhere"))
        self.assertTrue(any("LayoutPolicyTests.swift no longer reads" in p for p in source_policy_tests.check(self.tmp)))


class AdrLintTests(Sandbox):
    def setUp(self):
        super().setUp()
        self.copy("docs/adr", "Intent", "IntentTests", "IntentUITests", "scripts", "TailcatKit/build_xcframework.sh")
        self.record = next(p for p in (self.tmp / "docs/adr").glob("0046-*.md"))

    def test_repository_passes(self):
        self.assertEqual(adr_lint.lint(self.tmp), [])

    def test_unindexed_record_fails(self):
        (self.tmp / "docs/adr/0999-new-thing.md").write_text("# ADR-0999: New thing\n\n- Status: Accepted\n")
        self.assertTrue(any("0999-new-thing.md is missing from the index" in p for p in adr_lint.lint(self.tmp)))

    def test_title_drift_fails(self):
        text = self.record.read_text().splitlines()
        text[0] = "# ADR-0046: Renamed"
        self.record.write_text("\n".join(text))
        self.assertTrue(any("differs from the record" in p for p in adr_lint.lint(self.tmp)))

    def test_deleted_source_named_by_record_fails(self):
        (self.tmp / "Intent/Presentation/ConversationTranscriptViewportAnchor.swift").unlink()
        problems = adr_lint.lint(self.tmp)
        self.assertTrue(any("ConversationTranscriptViewportAnchor.swift, which does not exist" in p for p in problems))

    def test_superseded_record_skips_path_checks(self):
        self.record.write_text(self.record.read_text().replace("- Status: Accepted", "- Status: Superseded by ADR-0047"))
        (self.tmp / "Intent/Presentation/ConversationTranscriptViewportAnchor.swift").unlink()
        self.assertEqual([p for p in adr_lint.lint(self.tmp) if "0046" in p], [])

    def test_missing_status_fails(self):
        self.record.write_text(self.record.read_text().replace("- Status: Accepted", "Status unknown"))
        self.assertTrue(any("needs '- Status: Accepted'" in p for p in adr_lint.lint(self.tmp)))


class ToolingChecksTests(unittest.TestCase):
    def test_every_self_test_is_mapped(self):
        self.assertEqual(tooling_checks.verify_coverage(), [])

    def test_wrapper_change_selects_wrapper_tests_only(self):
        names = [a.name for a in tooling_checks.selected(["scripts/xcodebuild.sh"])]
        self.assertEqual(names, ["Xcode wrapper"])

    def test_editing_a_self_test_selects_its_area(self):
        names = [a.name for a in tooling_checks.selected(["scripts/test_ui_smoke_tests.py"])]
        self.assertEqual(names, ["UI test selection"])

    def test_app_source_change_selects_nothing(self):
        self.assertEqual(tooling_checks.selected(["Intent/App/AppCoordinator.swift"]), [])


class XcodebuildHookTests(unittest.TestCase):
    hook = load_hook()

    def run_hook(self, command: str) -> int:
        event = json.dumps({"tool_name": "Bash", "tool_input": {"command": command}})
        return subprocess.run([sys.executable, str(HOOK)], input=event, text=True, capture_output=True).returncode

    def test_blocks_direct_builds(self):
        for command in (
            "xcodebuild -scheme Intent build",
            "cd ios && xcodebuild test -sdk iphonesimulator",
            "DEVELOPER_DIR=/x xcrun xcodebuild -project Intent.xcodeproj",
            "env FOO=1 /usr/bin/xcodebuild build",
            "echo hi; xcodebuild",
            "(xcodebuild build)",
            "cat <<'EOF' > notes.txt\nhello\nEOF\nxcodebuild build",
        ):
            with self.subTest(command=command):
                self.assertEqual(self.run_hook(command), 2)

    def test_allows_wrapper_and_read_only_queries(self):
        for command in (
            "scripts/xcodebuild.sh build-ios",
            "SIM_UDID=1 scripts/xcodebuild.sh test-ios-unit",
            "xcodebuild -version",
            "grep -n xcodebuild scripts/xcodebuild.sh",
            "rg 'xcodebuild test' README.md",
            "git commit -m 'use the xcodebuild wrapper'",
            "python3 - <<'EOF'\ns = 'blocks direct `xcodebuild`'\nxcodebuild -scheme Intent\nEOF\necho done",
            'echo "run `xcodebuild` through the wrapper"',
        ):
            with self.subTest(command=command):
                self.assertEqual(self.run_hook(command), 0)

    def test_ignores_other_tools(self):
        event = json.dumps({"tool_name": "Read", "tool_input": {"file_path": "xcodebuild"}})
        self.assertEqual(subprocess.run([sys.executable, str(HOOK)], input=event, text=True).returncode, 0)


class IsolationCheckTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        shutil.copytree(ROOT / "scripts", self.tmp / "scripts")
        (self.tmp / "Intent").mkdir()

    def check(self, source: str) -> subprocess.CompletedProcess:
        path = self.tmp / "Intent/Message.swift"
        path.write_text(source)
        return subprocess.run([sys.executable, str(self.tmp / "scripts/isolation_check.py"), str(path)], capture_output=True, text=True)

    def test_nonisolated_type_calling_default_isolated_helper_fails(self):
        result = self.check(
            "enum Authorship {\n    static func isPerson(_ m: [String: String]) -> Bool { m.isEmpty }\n}\n\n"
            "nonisolated struct Message {\n    var metadata: [String: String]\n"
            "    var isFromPerson: Bool { Authorship.isPerson(metadata) }\n}\n"
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("uses Authorship", result.stderr)

    def test_implicit_self_member_from_default_isolated_extension_fails(self):
        result = self.check(
            "nonisolated struct Message {\n    var role = 0\n    var isAutomated: Bool { wakeAttribution != nil }\n}\n\n"
            "extension Message {\n    var wakeAttribution: String? { nil }\n}\n"
        )
        self.assertEqual(result.returncode, 1)
        self.assertIn("uses wakeAttribution", result.stderr)

    def test_nonisolated_helper_passes(self):
        result = self.check(
            "nonisolated enum Authorship {\n    static func isPerson(_ m: [String: String]) -> Bool { m.isEmpty }\n}\n\n"
            "nonisolated struct Message {\n    var metadata: [String: String]\n"
            "    var isFromPerson: Bool { Authorship.isPerson(metadata) }\n}\n"
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_awaited_and_main_actor_calls_pass(self):
        result = self.check(
            "final class Manager {\n    static func race() async -> Int { 0 }\n}\n\n"
            "nonisolated struct Socket {\n    func open() async -> Int { await Manager.race() }\n"
            "    @MainActor func show() -> Int { Manager.race2() }\n}\n"
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_shadowing_parameter_passes(self):
        result = self.check(
            "nonisolated struct Link {\n    static func parse(_ url: String) -> Bool { url.isEmpty }\n}\n\n"
            "extension Link {\n    var url: String? { nil }\n}\n"
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_repository_passes(self):
        self.assertEqual(subprocess.run([sys.executable, str(ROOT / "scripts/isolation_check.py")], capture_output=True).returncode, 0)


class SwiftEditHookTests(unittest.TestCase):
    hook = ROOT / ".claude" / "hooks" / "swift_edit_guard.py"

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        for rel in ("scripts", ".claude/hooks", "Intent", "IntentTests", "IntentUITests"):
            shutil.copytree(ROOT / rel, self.tmp / rel, symlinks=True)
        subprocess.run(["git", "init", "-q"], cwd=self.tmp, check=True)
        subprocess.run(["git", "add", "-A"], cwd=self.tmp, check=True)
        self.target = self.tmp / "Intent/Utils/LaunchOptions.swift"

    def run_hook(self, path: Path, tool: str = "Edit") -> subprocess.CompletedProcess:
        event = json.dumps({"tool_name": tool, "tool_input": {"file_path": str(path)}})
        return subprocess.run([sys.executable, str(self.tmp / ".claude/hooks/swift_edit_guard.py")], input=event, text=True, capture_output=True)

    def test_clean_edit_passes(self):
        self.assertEqual(self.run_hook(self.target).returncode, 0)

    def test_new_doc_comment_is_reported(self):
        self.target.write_text("/// Explains the type.\n" + self.target.read_text())
        result = self.run_hook(self.target)
        self.assertEqual(result.returncode, 2)
        self.assertIn("comment lines (budget 0; lines 1)", result.stderr)

    def test_tool_directive_is_allowed(self):
        self.target.write_text(self.target.read_text() + "// swiftlint:disable:next force_cast\n")
        self.assertEqual(self.run_hook(self.target).returncode, 0)

    def test_new_file_without_source_list_update_is_reported(self):
        new = self.tmp / "Intent/Utils/Fresh.swift"
        new.write_text("enum Fresh {}\n")
        result = self.run_hook(new, tool="Write")
        self.assertEqual(result.returncode, 2)
        self.assertIn("scripts/update-source-lists.sh", result.stderr)

    def test_non_swift_file_is_ignored(self):
        self.assertEqual(self.run_hook(self.tmp / "scripts/comment_budget.py").returncode, 0)


if __name__ == "__main__":
    unittest.main()
