"""Check the source mirror without invoking either compiler."""
from importlib.machinery import SourceFileLoader
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

loader = SourceFileLoader("dev_android", str(Path(__file__).resolve().parents[2] / "tools/dev-android"))
spec = importlib.util.spec_from_loader(loader.name, loader)
dev = importlib.util.module_from_spec(spec)
loader.exec_module(dev)


class MirrorTest(unittest.TestCase):
    def test_dirty_sources_deletions_and_apk_key(self):
        with tempfile.TemporaryDirectory() as folder:
            dev.ROOT = Path(folder)
            subprocess.run(["git", "init", "-q", folder], check=True)
            mirror = dev.ROOT / ".build-dev/src"
            source = dev.ROOT / "Sources/a.swift"
            dart = dev.ROOT / "flutter/lib/a.dart"
            abi = dev.ROOT / "tools/android-abi.sh"
            guard = dev.ROOT / "tools/android-link.py"
            resources = dev.ROOT / "tools/android-bundles.py"
            for file in (source, dart, abi, guard, resources):
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text("first")
            subprocess.run(["git", "add", "Sources"], cwd=folder, check=True)
            target = mirror / "Sources/a.swift"
            key = dev.snapshot("gate0", mirror)
            self.assertEqual((mirror / "tools/android-abi.sh").read_bytes(), abi.read_bytes())
            self.assertEqual((mirror / "tools/android-link.py").read_bytes(), guard.read_bytes())
            self.assertEqual((mirror / "tools/android-bundles.py").read_bytes(), resources.read_bytes())
            os.utime(target, (1, 1))
            os.utime(source, (2, 2))
            self.assertEqual(dev.snapshot("gate0", mirror), key)
            self.assertEqual(target.stat().st_mtime, 1)
            source.write_text("other")
            os.utime(source, (2, 2))
            self.assertEqual(dev.snapshot("gate0", mirror), key)
            self.assertEqual(target.read_text(), "other")
            # Restore the exact old content and timestamp. The builder must see a new write.
            os.utime(target, (2, 2))
            source.write_text("first")
            os.utime(source, (2, 2))
            self.assertEqual(dev.snapshot("gate0", mirror), key)
            self.assertEqual(target.read_text(), "first")
            self.assertGreater(target.stat().st_mtime, 2)
            source.unlink()
            dart.write_text("other")
            self.assertNotEqual(dev.snapshot("gate0", mirror), key)
            self.assertFalse(target.exists())
            dart.unlink()
            self.assertNotEqual(dev.snapshot("gate0", mirror), key)
            self.assertFalse((mirror / "flutter/lib/a.dart").exists())
            key = dev.snapshot("gate0", mirror)
            abi.write_text("other")
            self.assertNotEqual(dev.snapshot("gate0", mirror), key)
            self.assertEqual((mirror / "tools/android-abi.sh").read_bytes(), abi.read_bytes())


if __name__ == "__main__":
    unittest.main()
