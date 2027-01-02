import contextlib
import io
import json
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile
import textwrap
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[2] / ".github/affected.py"
SELECT_JOBS = runpy.run_path(str(SCRIPT))["select_jobs"]
PUBLISHING_JOBS = {
    "android", "windows", "cli", "consumer", "example-todo", "linux", "mac", "prebuilt-android", "prebuilt-windows",
    "publish", "release-files", "use-android", "use-windows",
}
PUSH_JOBS = PUBLISHING_JOBS | {"dart", "http", "tools"}
BRANCH_JOBS = PUSH_JOBS - {"cli", "publish"} | {"cli-branch"}


class JobSelectionTests(unittest.TestCase):
    def test_unrelated_and_test_only_changes(self):
        cases = {
            "docs/local-data.md": set(),
            "bridge/Sources/Editor.swift": set(),
            "flutter/test/drawing_test.dart": {"dart"},
            "tests/tools/affected_test.py": {"tools"},
            "tests/tools/android_network_test.sh": {"prebuilt-android"},
            "tests/tools/android_background_test.sh": {"prebuilt-android"},
            "tests/tools/android_launcher_test.py": {"prebuilt-android"},
            "tests/tools/android_permission_test.sh": {"prebuilt-android"},
            "tests/tools/android_notifications_test.sh": {"prebuilt-android"},
            "tests/tools/android_entries_test.sh": {"prebuilt-android"},
            "tests/tools/android_documents_test.sh": {"prebuilt-android"},
            "tests/tools/android_transfers_test.sh": {"prebuilt-android"},
            "tests/tools/TimeZoneDataTest.java": {"prebuilt-android"},
            "tests/tools/NotificationRecurrenceTest.java": {"prebuilt-android"},
            "tests/tools/PackageResourcesTest.java": {"prebuilt-android"},
            "tests/backup/BackupPolicyTest.java": {"prebuilt-android"},
            "tests/system-gestures/GestureExclusionRegionTest.java": {"prebuilt-android"},
            "tests/hello/baseline-bytes": {"use-android", "consumer", "prebuilt-android", "tools"},
            "tools/apk-size": {"use-android", "consumer", "prebuilt-android", "tools"},
            "data/Tests/LocalDataTests/NamesTests.swift": {"android", "consumer", "linux", "mac", "prebuilt-android"},
        }
        for path, jobs in cases.items():
            with self.subTest(path=path):
                self.assertEqual(set(SELECT_JOBS([path], "branch")), jobs)

    def test_cli_and_todo_keep_their_mac_and_android_checks(self):
        starter = {"android", "cli-branch", "consumer", "linux", "mac", "prebuilt-android"}
        for path in ("cli/Sources/Swf/Build.swift", "tools/ios-app", "docs/API-STATUS.md", "docs/flutter-status.tsv"):
            with self.subTest(path=path):
                self.assertEqual(set(SELECT_JOBS([path], "branch")), starter)
        gradle = "cli/Templates/Project/flutter/app/android/gradle.properties"
        self.assertEqual(set(SELECT_JOBS([gradle], "branch")), starter | {"use-android"})
        todo = "examples/todo/flutter/app/windows/runner/resources/app_icon.ico"
        self.assertEqual(set(SELECT_JOBS([todo], "branch")), starter | {"example-todo", "tools"})

    def test_native_runner_and_harness_changes_run_the_windows_message_checks(self):
        for directory in ("cli/Templates/Project/flutter/app", "examples/todo/flutter/app", "tests/gate0/app"):
            for source in ("main.cpp", "flutter_window.cpp", "flutter_window.h"):
                path = f"{directory}/windows/runner/{source}"
                with self.subTest(path=path):
                    self.assertIn("prebuilt-windows", SELECT_JOBS([path], "branch"))
        for test in ("windows_display_test.py", "windows_time_zone_test.c", "windows_time_zone_test.swift", "windows_time_zone_test.py"):
            self.assertEqual(set(SELECT_JOBS(["tests/tools/" + test], "branch")), {"prebuilt-windows", "linux"})
        self.assertEqual(SELECT_JOBS(["tests/tools/windows_plan_test.py"], "branch"), ["tools"])

    def test_timezone_pin_reaches_both_consumers(self):
        for path in ("tools/time-zones", "flutter/android/src/main/assets/swift-host-tz/zoneinfo64.res"):
            self.assertTrue({"use-windows", "use-android", "tools"} <= set(SELECT_JOBS([path], "branch")))
        self.assertEqual(SELECT_JOBS(["tools/windows-time-zones.ps1"], "branch"),
                         SELECT_JOBS(["tools/windows-swift.cmd"], "branch"))

    def test_platform_inputs_only_schedule_related_builds(self):
        for path in ("examples/add-to-app/android/settings.gradle.kts", "tools/android-screen", ".github/check-screen"):
            self.assertEqual(set(SELECT_JOBS([path], "branch")), {"example-todo", "prebuilt-android"})
        self.assertEqual(set(SELECT_JOBS(["examples/add-to-app/swift/Package.swift"], "branch")),
                         {"example-todo", "mac", "android", "prebuilt-android", "consumer", "linux"})
        self.assertEqual(set(SELECT_JOBS(["tools/windows_plan.py"], "branch")),
                         {"windows", "consumer", "linux", "prebuilt-windows", "tools", "use-windows"})
        self.assertEqual(set(SELECT_JOBS(["hostnet/rust/src/lib.rs"], "branch")),
                         {"windows", "consumer", "http", "linux", "prebuilt-windows", "use-windows"})
        self.assertEqual(set(SELECT_JOBS(["tools/android-build.sh"], "branch")),
                         {"android", "cli-branch", "consumer", "example-todo", "linux", "mac", "prebuilt-android", "use-android"})

        self.assertEqual(set(SELECT_JOBS(["tools/android-dex"], "branch")),
                         {"android", "cli-branch", "consumer", "example-todo", "linux", "mac", "prebuilt-android", "use-android", "tools"})

    def test_shared_swift_runs_both_archive_consumers_and_the_mac_tests(self):
        jobs = {"windows", "android", "cli-branch", "consumer", "example-todo", "linux", "mac", "prebuilt-android",
                "prebuilt-windows", "use-android", "use-windows"}
        self.assertEqual(set(SELECT_JOBS(["engine/Sources/_SwiftUICore/View.swift"], "branch")), jobs)
        self.assertEqual(set(SELECT_JOBS(["flutter/lib/src/native.dart"], "branch")), jobs | {"dart"})
        self.assertEqual(set(SELECT_JOBS(["docs/prebuilt.md"], "branch")), jobs | {"release-files"})

    def test_main_builds_and_checks_fresh_release_artifacts(self):
        self.assertEqual(set(SELECT_JOBS(["cli/Sources/Swf/Build.swift"], "main")), PUBLISHING_JOBS)
        self.assertEqual(set(SELECT_JOBS(["flutter/test/drawing_test.dart"], "main")), PUBLISHING_JOBS | {"dart"})
        self.assertEqual(set(SELECT_JOBS(["hostnet/rust/src/lib.rs"], "main")), PUBLISHING_JOBS | {"http"})

    def test_unknown_paths_and_tags_run_all_jobs_in_their_lane(self):
        with contextlib.redirect_stderr(io.StringIO()) as stderr:
            self.assertEqual(set(SELECT_JOBS(["docs/local-data.md", "new-build-input"], "branch")), BRANCH_JOBS)
            self.assertEqual(set(SELECT_JOBS([".github/workflows/ci.yml"], "main")), PUSH_JOBS)
        self.assertIn("Running all jobs", stderr.getvalue())
        self.assertEqual(set(SELECT_JOBS([], "tag")), PUSH_JOBS)


class WorkflowTests(unittest.TestCase):
    def test_workflow_dependencies_and_publish_guard(self):
        # Exercise the actual publication step. A failed, skipped or missing
        # selected check must block the write even if GitHub starts this job.
        workflow = (SCRIPT.parent / "workflows/ci.yml").read_text()
        jobs = runpy.run_path(str(SCRIPT))["NEEDS"]
        for name, expected in jobs.items():
            block = re.split(r"\n  [a-z-]+:", workflow.split(f"\n  {name}:\n", 1)[1])[0]
            needs = set(re.search(r"needs: \[([^\]]+)\]", block)[1].replace(",", " ").split())
            if name == "publish":
                self.assertEqual(needs, (PUSH_JOBS - {"publish"}) | {"affected"})
            else:
                self.assertEqual(needs, expected | {"affected"}, name)
            self.assertIn(f"contains(fromJSON(needs.affected.outputs.jobs), '{name}')", block)

        code = textwrap.dedent(workflow.split("python3 - <<'PYTHON'\n", 1)[1].split("          PYTHON", 1)[0])
        def check(plan, results):
            with patch.dict("os.environ", {"JOB_PLAN": json.dumps(sorted(plan)),
                                                        "JOB_RESULTS": json.dumps(results)}):
                exec(code, {})
        results = {job: {"result": "success"} for job in PUSH_JOBS - {"publish"}}
        check(PUSH_JOBS, results)
        for job in results:
            for outcome in ("failure", "skipped", "cancelled", None):
                changed = results.copy()
                if outcome:
                    changed[job] = {"result": outcome}
                else:
                    del changed[job]
                with self.subTest(job=job, outcome=outcome), self.assertRaises(SystemExit):
                    check(PUSH_JOBS, changed)
        check(PUBLISHING_JOBS, {job: results[job] for job in PUBLISHING_JOBS - {"publish"}})


class GitComparisonTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name)
        self.git("init", "-q", "-b", "main")
        self.commit("README.md")

    def git(self, *arguments):
        subprocess.run(["git", "-c", "user.name=CI Test", "-c", "user.email=test", "-c", "commit.gpgsign=false",
                        "-c", "core.hooksPath=/dev/null", *arguments], cwd=self.repo, check=True, capture_output=True)

    def commit(self, path):
        file = self.repo / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text("example\n", encoding="utf-8")
        self.git("add", "--", path)
        self.git("commit", "-qm", "Change an input")

    def plan(self, mode, base, head="HEAD"):
        result = subprocess.run([sys.executable, str(SCRIPT), "--mode", mode, "--base", base, "--head", head],
                                cwd=self.repo, check=True, capture_output=True, text=True)
        return set(json.loads(result.stdout)), result.stderr

    def test_branch_compares_from_merge_base(self):
        self.git("switch", "-qc", "feature")
        self.commit("flutter/test/space and\nnewline.dart")
        self.git("switch", "-q", "main")
        self.commit("tools/publish-release")
        self.assertEqual(self.plan("branch", "main", "feature"), ({"dart"}, ""))

    def test_main_compares_complete_push_and_catches_renamed_away_inputs(self):
        self.commit("flutter/test/old.dart")
        (self.repo / "docs").mkdir()
        self.git("mv", "flutter/test/old.dart", "docs/retired.md")
        self.git("commit", "-qm", "Move a test out of the suite")
        self.commit("hostnet/rust/src/lib.rs")
        self.assertEqual(self.plan("main", "HEAD~2"), (PUBLISHING_JOBS | {"dart", "http"}, ""))

    def test_unknown_base_runs_all_jobs(self):
        jobs, error = self.plan("branch", "missing")
        self.assertEqual(jobs, BRANCH_JOBS)
        self.assertIn("Could not compare Git revisions", error)

    def test_valid_empty_branch_diff_skips_checks(self):
        self.assertEqual(self.plan("branch", "main"), (set(), ""))


if __name__ == "__main__":
    unittest.main()
