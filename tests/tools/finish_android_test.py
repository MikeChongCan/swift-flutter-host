"""The publishable Android archive must preserve the Linux consumer's inputs."""
import json
from pathlib import Path
import runpy
import tarfile
import tempfile
import unittest

finish = runpy.run_path(str(Path(__file__).resolve().parents[2] / ".github/finish-android.py"))["finish"]


class FinishAndroidTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        work = Path(temp.name)
        root = work / "framework"
        linux = root / "macros/linux-x64/SwiftUIMacros"
        linux.parent.mkdir(parents=True)
        linux.write_bytes(b"linux")
        linux.chmod(0o755)
        (root / "manifest.json").write_text(json.dumps({
            "commit": "current", "target": "android-arm64", "hosts": ["linux-x64"], "modules": ["SwiftUI"]
        }))
        self.source = work / "framework.tar.gz"
        self.root = root
        self.pack()
        self.plugin = work / "SwiftUIMacros"
        self.plugin.write_bytes(b"mac")
        self.result = work / "final.tar.gz"

    def pack(self):
        with tarfile.open(self.source, "w:gz") as pack:
            pack.add(self.root, self.root.name)

    def test_only_hosts_and_plugin_change(self):
        finish(self.source, self.plugin, self.result, "current")
        with tarfile.open(self.source) as before, tarfile.open(self.result) as after:
            mac = "framework/macros/macos-arm64/SwiftUIMacros"
            self.assertCountEqual(after.getnames(), before.getnames() + [mac])
            self.assertEqual(after.getmember(mac).mode, 0o755)
            self.assertEqual(after.extractfile(mac).read(), self.plugin.read_bytes())
            for entry in before:
                self.assertEqual(after.getmember(entry.name).mode, entry.mode)
                if entry.name == "framework/manifest.json":
                    expected = json.load(before.extractfile(entry))
                    expected["hosts"].append("macos-arm64")
                    self.assertEqual(json.load(after.extractfile(entry.name)), expected)
                elif entry.isfile():
                    self.assertEqual(after.extractfile(entry.name).read(), before.extractfile(entry).read())

    def test_names_the_archive_and_the_failed_check(self):
        manifest = self.root / "manifest.json"
        original = json.loads(manifest.read_text())
        for field, value, error in [
            ("commit", "current-changed", "commit.*current-changed.*expected current"),
            ("target", "other", "target.*other"),
            ("hosts", ["macos-arm64"], "hosts.*macos-arm64"),
        ]:
            with self.subTest(field=field):
                manifest.write_text(json.dumps({**original, field: value}))
                self.pack()
                with self.assertRaisesRegex(ValueError, "framework.tar.gz.*" + error):
                    finish(self.source, self.plugin, self.result, "current")

    def test_requires_both_plugins_and_will_not_overwrite_one(self):
        self.plugin.write_bytes(b"")
        with self.assertRaisesRegex(ValueError, "Mac plug-in"):
            finish(self.source, self.plugin, self.result, "current")
        self.plugin.write_bytes(b"mac")
        mac = self.root / "macros/macos-arm64/SwiftUIMacros"
        mac.parent.mkdir()
        mac.write_bytes(b"previous")
        self.pack()
        with self.assertRaisesRegex(ValueError, "already.*Mac plug-in"):
            finish(self.source, self.plugin, self.result, "current")
        mac.unlink()
        linux = self.root / "macros/linux-x64/SwiftUIMacros"
        linux.write_bytes(b"")
        self.pack()
        with self.assertRaisesRegex(ValueError, "Linux plug-in"):
            finish(self.source, self.plugin, self.result, "current")
        linux.unlink()
        self.pack()
        with self.assertRaisesRegex(ValueError, "Linux plug-in"):
            finish(self.source, self.plugin, self.result, "current")


if __name__ == "__main__":
    unittest.main()
