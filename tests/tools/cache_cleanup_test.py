import importlib.util
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path
import tempfile
import tarfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
CACHE_PATH = ROOT / ".github/actions/dependencies/cache.py"
CLEANUP_PATH = ROOT / ".github/actions/dependencies/cache_cleanup.py"


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class FakeCleanupAPI:
    def __init__(self, records, branch_snapshots, default="main"):
        self.records = records
        self.branch_snapshots = branch_snapshots
        self.default = default
        self.branch_calls = 0
        self.deleted = []

    def repository_info(self):
        return {"default_branch": self.default}

    def branches(self):
        index = min(self.branch_calls, len(self.branch_snapshots) - 1)
        self.branch_calls += 1
        return {"refs/heads/" + name for name in self.branch_snapshots[index]}

    def caches(self):
        return self.records

    def delete_cache(self, cache_id):
        self.deleted.append(cache_id)
        return True


class CacheCleanupTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.workspace = self.root / "workspace"
        self.output = self.root / "github-output"
        self.runner_temp = self.root / "runner-temp"
        self.gradle_home = self.root / "gradle-home"
        self.app = self.workspace / "tests/gate0/app"
        self.wrapper = self.app / "android/gradle/wrapper/gradle-wrapper.properties"
        self.wrapper.parent.mkdir(parents=True)
        self.wrapper.write_text(
            "distributionUrl=https\\://services.gradle.org/distributions/gradle-9.5.0-all.zip\n",
            encoding="utf-8",
        )
        (self.app / "pubspec.yaml").write_text("name: gate0\n", encoding="utf-8")
        (self.app / "pubspec.lock").write_text("packages: {}\n", encoding="utf-8")
        flutter = self.workspace / "flutter"
        flutter.mkdir(parents=True)
        (flutter / "pubspec.yaml").write_text("name: flutter_backend\n", encoding="utf-8")
        self.env = {
            "GITHUB_WORKSPACE": str(self.workspace),
            "RUNNER_TEMP": str(self.runner_temp),
            "GITHUB_OUTPUT": str(self.output),
            "CACHE_KIND": "gradle",
            "CACHE_PHASE": "restore",
            "CACHE_KEY": "test-key",
            "GRADLE_USER_HOME": str(self.gradle_home),
            "RUNNER_OS": "Linux",
            "RUNNER_ARCH": "X64",
            "ImageOS": "ubuntu24",
            "ImageVersion": "20261201.1.0",
            "FLUTTER_VERSION": "3.50.1",
            "GITHUB_REF_TYPE": "branch",
        }
        self.env_patch = patch.dict(os.environ, self.env)
        self.env_patch.start()
        self.addCleanup(self.env_patch.stop)
        self.cache = load_module("dependency_cache", CACHE_PATH)
        self.cleanup_tool = load_module("cache_cleanup", CLEANUP_PATH)

    def write_gradle_file(self, relative, data):
        path = self.gradle_home / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def test_sparse_checkout_uses_unpacked_android_consumer_for_gradle_key(self):
        def key():
            self.output.write_text("", encoding="utf-8")
            self.cache.config()
            return self.output.read_text(encoding="utf-8").splitlines()[0]

        expected = key()
        # The archive job checks out only the actions and versions. check-android
        # unpacks both inputs under RUNNER_TEMP/check before restoring the cache.
        root = self.runner_temp / "check"
        (root / "consumer").mkdir(parents=True)
        (root / "framework").mkdir()
        self.app.rename(root / "consumer/app")
        (self.workspace / "flutter").rename(root / "framework/flutter")
        self.assertEqual(key(), expected)
        wrapper = root / "consumer/app" / self.wrapper.relative_to(self.app)
        wrapper.write_text("distributionUrl=gradle-9.6.0-bin.zip\n", encoding="utf-8")
        self.assertNotEqual(key(), expected)
        wrapper.unlink()
        with self.assertRaisesRegex(ValueError, "missing Gradle wrapper version"):
            key()

    def test_pack_and_restore_modules_without_wrapper_distributions(self):
        current = self.write_gradle_file(
            "wrapper/dists/gradle-9.5.0-all/hash/gradle-9.5.0-all/bin/gradle", b"current"
        )
        old_bin = self.write_gradle_file(
            "wrapper/dists/gradle-9.5.0-bin/hash/gradle-9.5.0/bin/gradle", b"same-version-bin"
        )
        old_version = self.write_gradle_file(
            "wrapper/dists/gradle-8.14.3-bin/hash/gradle-8.14.3/bin/gradle", b"old-version"
        )
        modules = self.write_gradle_file("caches/modules-2/metadata-2.107/metadata.bin", b"metadata")

        roots = self.cache.paths("main")
        self.assertEqual(roots, [self.gradle_home / "caches/modules-2"])
        self.cache.pack("main")
        folder = self.runner_temp / "sf-dependencies/gradle/main"
        archive = folder / "cache.tar"
        self.assertTrue(archive.is_file())
        with tarfile.open(archive, "r:") as pack:
            contents = [pack.extractfile(item).read() for item in pack if item.isfile()]
        self.assertNotIn(b"current", contents)
        self.assertIn(b"metadata", contents)
        self.assertNotIn(b"same-version-bin", contents)
        self.assertNotIn(b"old-version", contents)

        modules.unlink()
        self.cache.unpack("main")
        self.assertEqual(current.read_bytes(), b"current")
        self.assertEqual(modules.read_bytes(), b"metadata")
        self.assertEqual(old_bin.read_bytes(), b"same-version-bin")
        self.assertEqual(old_version.read_bytes(), b"old-version")

    def test_gradle_key_version_changes_without_changing_cargo_layout(self):
        self.cache.config()
        gradle_key = self.output.read_text(encoding="utf-8").splitlines()[0]
        self.assertIn("key=deps-v2-Linux-X64-ubuntu24-20261201.1.0-gradle-3.50.1-", gradle_key)

        rust = self.workspace / "hostnet/rust"
        rust.mkdir(parents=True)
        (rust / "Cargo.toml").write_text("[package]\nname='hostnet'\n", encoding="utf-8")
        (rust / "Cargo.lock").write_text("version = 4\n", encoding="utf-8")
        self.output.write_text("", encoding="utf-8")
        self.env_patch.stop()
        cargo_env = dict(self.env, CACHE_KIND="cargo", RUST_VERSION="1.99.0", GITHUB_REF_TYPE="tag")
        self.env_patch = patch.dict(os.environ, cargo_env)
        self.env_patch.start()
        self.addCleanup(self.env_patch.stop)
        cargo = load_module("cargo_dependency_cache", CACHE_PATH)
        cargo.config()
        cargo_key = self.output.read_text(encoding="utf-8").splitlines()[0]
        self.assertIn("key=deps-v1-Linux-X64-ubuntu24-20261201.1.0-cargo-1.99.0-", cargo_key)

    def test_cleanup_deletes_only_old_cache_from_deleted_branch_and_rechecks(self):
        now = datetime(2026, 12, 28, 12, tzinfo=timezone.utc)
        old = (now - timedelta(days=2)).isoformat().replace("+00:00", "Z")
        recent = (now - timedelta(days=1)).isoformat().replace("+00:00", "Z")
        records = [
            {"id": 1, "ref": "refs/heads/main", "size_in_bytes": 100, "last_accessed_at": old},
            {"id": 2, "ref": "refs/heads/live", "size_in_bytes": 200, "last_accessed_at": old},
            {"id": 3, "ref": "refs/tags/v1.0.0", "size_in_bytes": 300, "last_accessed_at": old},
            {"id": 4, "ref": "refs/pull/7/merge", "size_in_bytes": 400, "last_accessed_at": old},
            {"id": 5, "ref": "refs/heads/deleted/deep", "size_in_bytes": 500, "last_accessed_at": old},
            {"id": 6, "ref": "refs/heads/recently-deleted", "size_in_bytes": 600, "last_accessed_at": recent},
            {"id": 7, "ref": "refs/heads/recreated", "size_in_bytes": 700, "last_accessed_at": old},
            {"id": 8, "ref": "refs/heads/never-accessed", "size_in_bytes": 800, "created_at": old},
            {"id": "9", "ref": "refs/heads/bad-id", "size_in_bytes": 900, "last_accessed_at": old},
        ]
        api = FakeCleanupAPI(records, [
            ["main", "live"],
            ["main", "live"],
            ["main", "live", "recreated"],
            ["main", "live", "recreated"],
        ])

        stats = self.cleanup_tool.cleanup(api, now=now)

        self.assertEqual(api.deleted, [5, 8])
        self.assertEqual(stats["scanned"], 9)
        self.assertEqual(stats["eligible"], 3)
        self.assertEqual(stats["eligible_bytes"], 2000)
        self.assertEqual(stats["deleted"], 2)
        self.assertEqual(stats["deleted_bytes"], 1300)
        self.assertEqual(stats["skipped_recreated"], 1)
        self.assertEqual(api.branch_calls, 4)

    def test_cleanup_fails_before_deleting_when_branch_inventory_fails(self):
        old = "2026-01-01T00:00:00Z"
        api = FakeCleanupAPI(
            [{"id": 10, "ref": "refs/heads/deleted", "size_in_bytes": 1, "last_accessed_at": old}],
            [["main"]],
        )
        branches = api.branches

        def fail_on_second_branches():
            if api.branch_calls:
                raise RuntimeError("branch inventory unavailable")
            return branches()

        api.branches = fail_on_second_branches
        with self.assertRaisesRegex(RuntimeError, "branch inventory unavailable"):
            self.cleanup_tool.cleanup(api, now=datetime(2026, 12, 28, tzinfo=timezone.utc))
        self.assertEqual(api.deleted, [])

    def test_workflow_is_scheduled_only_and_gradle_saves_are_main_only(self):
        workflow = (ROOT / ".github/workflows/cache-cleanup.yml").read_text(encoding="utf-8")
        self.assertIn("  schedule:", workflow)
        self.assertNotIn("workflow_dispatch:", workflow)
        self.assertNotIn("push:", workflow)
        self.assertIn("actions: write", workflow)
        self.assertIn("contents: read", workflow)
        self.assertIn("persist-credentials: false", workflow)

        action = (ROOT / ".github/actions/dependencies/action.yml").read_text(encoding="utf-8")
        self.assertIn("if: github.ref_type != 'tag'", action.split("    - id: restore\n", 1)[0])
        pack_step = action.split("    - id: pack\n", 1)[1].split("    - name: Save dependencies", 1)[0]
        self.assertIn("inputs.kind != 'gradle' || github.ref == 'refs/heads/main'", pack_step)
        self.assertIn("!startsWith(github.event_name, 'pull_request')", pack_step)


if __name__ == "__main__":
    unittest.main()
