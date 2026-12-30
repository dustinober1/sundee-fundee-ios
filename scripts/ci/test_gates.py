#!/usr/bin/env python3
"""Regression checks for Phase 0 gates (stdlib only)."""

import contextlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from project_parity import check, generate, PROJECT, ROOT
from lifecycle_schema_parity import audit as lifecycle_schema_audit
from verify_test_counts import counts


class TestCountGateTests(unittest.TestCase):
    def test_cli_fails_closed_for_missing_and_below_floor_logs(self):
        with tempfile.TemporaryDirectory(prefix="sf-count-test-") as directory:
            log = Path(directory) / "tests.log"
            command = ["python3", str(ROOT / "scripts/ci/verify_test_counts.py"),
                       str(log), "--min-xctest", "1000", "--min-swift-testing", "240"]
            self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)
            for text, expected in [
                ("** TEST SUCCEEDED **", 1),
                ("Test Suite 'All tests' passed at today.\n Executed 999 tests, with 0 failures\n"
                 "✔ Test run with 255 tests passed after 1 second.", 1),
                ("Test Suite 'All tests' passed at today.\n Executed 1093 tests, with 0 failures\n"
                 "✔ Test run with 255 tests passed after 1 second.", 0),
            ]:
                log.write_text(text)
                result = subprocess.run(command, capture_output=True)
                self.assertEqual(result.returncode, expected)

    def test_real_aggregate_and_swift_footer(self):
        self.assertEqual(counts(
            "Test Suite 'All tests' passed at today.\n"
            " Executed 1093 tests, with 0 failures\n"
            "✔ Test run with 255 tests in 35 suites passed after 1 second.\n"), (1093, 255))

    def test_zero_and_missing_summaries(self):
        for log in ("", "** TEST SUCCEEDED **", "Executed 9999 tests, with 0 failures",
                    "Test Suite 'OneSuite' passed at today.\n Executed 9999 tests, with 0 failures"):
            self.assertEqual(counts(log), (0, 0))

    def test_truncated_or_unfinished_run_is_not_success(self):
        self.assertEqual(counts("◇ Test run started.\nTest Suite 'All tests' started"), (0, 0))

    def test_selected_suite_footer(self):
        self.assertEqual(counts(
            "Test Suite 'Selected tests' passed at today.\n Executed 1 test, with 0 failures"), (1, 0))

    def test_skipped_tests_cannot_satisfy_xctest_floor(self):
        self.assertEqual(counts(
            "Test Suite 'Selected tests' passed at today.\n"
            " Executed 1108 tests, with 7 tests skipped and 0 failures"), (1101, 0))
        self.assertEqual(counts(
            "Test Suite 'All tests' passed at today.\n"
            " Executed 1000 tests, with 1000 tests skipped and 0 failures"), (0, 0))

    def test_later_ui_runner_does_not_hide_unit_aggregate(self):
        self.assertEqual(counts(
            "Test Suite 'Selected tests' passed at today.\n"
            " Executed 1129 tests, with 7 tests skipped and 0 failures\n"
            "Test Suite 'All tests' passed at later.\n"
            " Executed 3 tests, with 0 failures\n"), (1122, 0))


class ProjectParityTests(unittest.TestCase):
    def test_moved_and_added_tests_are_detected_without_source_mutation(self):
        with tempfile.TemporaryDirectory(prefix="sf-parity-test-") as directory:
            root = Path(directory) / "fixture"
            app = root / "SundeeFundeeApp"
            tests = root / "SundeeFundee/Tests"
            app.mkdir(parents=True)
            tests.mkdir(parents=True)
            (app / "project.yml").write_text(
                "name: SundeeFundee\n"
                "targets:\n"
                "  Tests:\n"
                "    type: bundle.unit-test\n"
                "    platform: iOS\n"
                "    sources:\n"
                "      - path: ../SundeeFundee/Tests\n")
            original = tests / "OriginalTests.swift"
            original.write_text("// fixture\n")
            output = Path(directory) / "baseline"
            output.mkdir()
            shutil.copytree(generate(root, output), root / PROJECT)
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(check(root, root / PROJECT), 0)
                for operation in ("move", "add"):
                    if operation == "move":
                        original.rename(tests / "MovedTests.swift")
                    else:
                        (tests / "NewTests.swift").write_text("// additional test\n")
                    output = Path(directory) / operation
                    output.mkdir()
                    before = (root / PROJECT / "project.pbxproj").read_bytes()
                    self.assertEqual(check(root, generate(root, output)), 1)
                    self.assertEqual((root / PROJECT / "project.pbxproj").read_bytes(), before)

    def test_wrong_generator_version_is_actionable(self):
        with tempfile.TemporaryDirectory(prefix="sf-version-test-") as directory:
            root = Path(directory)
            (root / ".ci-toolchain.json").write_text('{"xcodegen_version":"0.0.0"}')
            result = subprocess.run(
                ["python3", str(ROOT / "scripts/ci/project_parity.py"), "--root", str(root)],
                capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Expected XcodeGen 0.0.0", result.stderr)

    def test_dirty_shared_scheme_is_detected(self):
        with tempfile.TemporaryDirectory(prefix="sf-scheme-test-") as directory:
            root = Path(directory) / "fixture"
            generated = Path(directory) / "generated"
            for path in [root / PROJECT, generated]:
                (path / "xcshareddata/xcschemes").mkdir(parents=True)
                (path / "project.pbxproj").write_text("same project")
            relative = Path("xcshareddata/xcschemes/Tests.xcscheme")
            (root / PROJECT / relative).write_text("<Scheme version='1.3'/>")
            (generated / relative).write_text("<Scheme version='1.7'/>")
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(check(root, generated), 1)


class LifecycleSchemaParityTests(unittest.TestCase):
    def test_checked_in_registry_matches_cloudkit_schema(self):
        self.assertEqual(lifecycle_schema_audit(ROOT), [])


class ToolchainTests(unittest.TestCase):
    def test_missing_pinned_xcode_fails_without_switching_system_selection(self):
        with tempfile.TemporaryDirectory(prefix="sf-xcode-test-") as directory:
            env = dict(os.environ, GITHUB_ENV=str(Path(directory) / "env"))
            # If this machine has the pin installed, selection is a successful
            # process-local DEVELOPER_DIR export, not a global xcode-select.
            result = subprocess.run(
                ["python3", str(ROOT / "scripts/ci/toolchain.py"), "select-xcode"],
                env=env, capture_output=True, text=True)
            if result.returncode:
                self.assertIn("Pinned Xcode is missing", result.stderr)
                self.assertFalse(Path(env["GITHUB_ENV"]).exists())
            else:
                self.assertIn("DEVELOPER_DIR=", Path(env["GITHUB_ENV"]).read_text())


if __name__ == "__main__":
    unittest.main()
