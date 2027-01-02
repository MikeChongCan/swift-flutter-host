"""Print the CI jobs needed for a push, tag, or branch comparison."""

import argparse
import json
import os
import subprocess
import sys


NEEDS = {
    "dart": set(),
    "tools": set(),
    "linux": set(),
    "http": set(),
    "prebuilt-android": set(),
    "prebuilt-windows": {"linux"},
    "android": {"prebuilt-android"},
    "windows": {"prebuilt-windows"},
    "consumer": set(),
    "cli": {"mac"},
    "cli-branch": {"prebuilt-android"},
    "example-todo": {"prebuilt-android"},
    "use-android": {"prebuilt-android", "consumer"},
    "mac": {"android", "prebuilt-android", "consumer", "linux"},
    "use-windows": {"prebuilt-windows", "consumer"},
    "release-files": {"mac", "prebuilt-windows", "example-todo"},
    # Publish also waits for every selected check. These jobs verify the fresh artifacts on every push.
    "publish": {"android", "windows", "cli", "release-files", "use-android", "use-windows"},
}

CLI = {"cli", "cli-branch", "mac"}
ANDROID = CLI | {"use-android", "example-todo"}
WINDOWS = {"windows", "use-windows"}
ARCHIVES = ANDROID | WINDOWS
CONSUMER = {"use-android", "mac", "use-windows"}

# The first match wins. A trailing slash matches a directory and everything under it.
PATH_JOBS = (
    (("bridge/", "website/", "engine/docs/", ".github/workflows/bridge.yml", ".github/workflows/docs.yml",
      "AGENTS.md", "README.md", "ROADMAP.md", "VISION.md", "examples/todo/README.md"), set()),
    (("LICENSE", "PROVENANCE.md", "licenses/", "docs/prebuilt.md", "tools/prebuilt", "tools/prebuilt-modules/"),
     ARCHIVES | {"release-files"}),
    (("tools/publish-release",), {"release-files"}),
    ((".github/finish-android.py",), {"mac", "tools"}),
    ((".github/check-android",), {"mac", "use-android"}),
    (("tools/build-macro",), {"mac"}),
    (("docs/API-STATUS.md", "docs/flutter-status.tsv", "tools/ios-app", "tests/tools/ios_app_test.sh"), CLI),
    (("tools/share",), CLI | {"tools"}),
    (("tools/image-assets", "tools/time-zones"), ARCHIVES | {"tools"}),
    (("flutter/android/src/main/assets/swift-host-tz/",), ARCHIVES | {"dart", "tools"}),
    (("tools/windows_plan.py",), WINDOWS | {"tools"}),
    (("tests/tools/windows_display_test.py", "tests/tools/windows_time_zone_test.c", "tests/tools/windows_time_zone_test.swift", "tests/tools/windows_time_zone_test.py"), {"prebuilt-windows"}),
    ((".github/windows-run.cmd", "tools/gate0-windows.cmd", "tools/windows-swift.cmd", "tools/windows-prebuilt.ps1",
      "tools/windows-time-zones.ps1"),
     WINDOWS),
    (("tools/android-swift", "tools/android-build.sh", "tools/android-abi.sh", "tools/android-apk", "tools/android-check", "tools/check-swift"),
     ANDROID),
    (("cli/versions.env",), set(NEEDS)),
    (("cli/Templates/Project/flutter/app/android/gradle.properties",), CLI | {"use-android"}),
    (("cli/",), CLI),
    # CLI compares the starter's layout with Todo. Tool tests check Todo's list of generated paths.
    (("examples/todo/",), CLI | {"example-todo", "tools"}),
    # Both Android examples use the same arm64 archive and job.
    # The Swift editor also has host tests on Mac.
    (("examples/add-to-app/swift/",), {"example-todo", "mac"}),
    (("examples/add-to-app/", "tools/android-screen", ".github/check-screen"), {"example-todo"}),
    (("data/Tests/", "engine/Tests/"), {"linux", "mac"}),
    (("tests/FlutterBackendTests/",), {"mac"}),
    (("hostnet/rust/",), WINDOWS | {"http", "linux"}),
    (("hostnet/",), ARCHIVES | {"linux"}),
    (("addons/PostHog/",), {"linux"}),
    (("Package.swift", "Package.resolved", "Sources/", "data/", "engine/"), ARCHIVES),
    (("flutter/test/", "tests/gate0/app/test/"), {"dart"}),
    (("flutter/",), ARCHIVES | {"dart"}),  # Both archives ship the Flutter package.
    (("tests/gate0/",), CONSUMER | {"dart", "windows"}),
    (("tests/prebuilt/",), CONSUMER),
    (("tests/backup/", "tests/system-gestures/", "tests/tools/android_network_test.sh", "tests/tools/android_attach_test.sh",
      "tests/tools/android_background_test.sh", "tests/tools/android_launcher_test.py", "tests/tools/android_permission_test.sh",
      "tests/tools/android_documents_test.sh",
      "tests/tools/android_transfers_test.sh", "tests/tools/android_notifications_test.sh", "tests/tools/android_entries_test.sh",
      "tests/tools/TimeZoneDataTest.java", "tests/tools/NotificationRecurrenceTest.java", "tests/tools/PackageResourcesTest.java"), {"prebuilt-android"}),
    (("tools/android-bundles.py", "tools/android-link.py", "tools/android-icu.c", "tools/android-dex"), ANDROID | {"tools"}),
    (("tests/hello/", "tools/apk-size"), {"use-android", "tools"}),
    (("tests/tools/",), {"tools"}),
)


def jobs_for_path(path):
    for patterns, jobs in PATH_JOBS:
        if any(path.startswith(pattern) if pattern.endswith("/") else path == pattern for pattern in patterns):
            # The Windows SDK harness compares the starter, Todo and Gate 0.
            if path.endswith(("/windows/runner/main.cpp", "/windows/runner/flutter_window.cpp",
                              "/windows/runner/flutter_window.h")):
                return jobs | {"prebuilt-windows"}
            return jobs
    if path.startswith("docs/") and path.endswith((".md", ".mdx", ".mdoc")):
        return set()
    return None


def select_jobs(paths, mode):
    available = NEEDS.keys() - ({"cli", "publish"} if mode == "branch" else {"cli-branch"})
    if mode == "tag" or paths is None:
        return sorted(available)

    selected = {"publish"} if mode == "main" else set()
    for path in paths:
        jobs = jobs_for_path(path)
        if jobs is None:
            print(f"Unclassified path {path!r}. Running all jobs.", file=sys.stderr)
            return sorted(available)
        selected.update(jobs & available)

    pending = list(selected)
    while pending:
        needed = NEEDS[pending.pop()] - selected
        selected.update(needed)
        pending.extend(needed)
    return sorted(selected)


def git(*arguments):
    return subprocess.run(["git", *arguments], check=True, capture_output=True).stdout


def changed_paths(base, head, mode):
    if not base:
        raise ValueError("missing comparison base")
    base = git("rev-parse", "--verify", "--end-of-options", f"{base}^{{commit}}").decode().strip()
    head = git("rev-parse", "--verify", "--end-of-options", f"{head}^{{commit}}").decode().strip()
    if mode == "branch":
        [base] = git("merge-base", "--all", base, head).decode().splitlines()
    # Include both sides of renames, and preserve whitespace and non-UTF-8 filenames.
    names = git("diff", "--name-only", "-z", "--no-renames", base, head, "--")
    return [os.fsdecode(name) for name in names.split(b"\0") if name]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", required=True, choices=("main", "branch", "tag"))
    parser.add_argument("--base", help="previous commit for main or the target branch for a branch comparison")
    parser.add_argument("--head", default="HEAD")
    args = parser.parse_args()

    paths = None
    if args.mode != "tag":
        try:
            paths = changed_paths(args.base, args.head, args.mode)
        except (OSError, ValueError, subprocess.CalledProcessError):
            print("Could not compare Git revisions. Running all jobs.", file=sys.stderr)
    print(json.dumps(select_jobs(paths, args.mode), separators=(",", ":")))


if __name__ == "__main__":
    main()
