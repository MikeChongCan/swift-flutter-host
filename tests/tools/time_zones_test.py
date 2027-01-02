"""The source tree and both prebuilt packages must ship one complete ICU set."""
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zlib

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "flutter/android/src/main/assets/swift-host-tz"
TOOL = ROOT / "tools/time-zones"
FILES = {"metaZones.res", "timezoneTypes.res", "windowsZones.res", "zoneinfo64.res"}


class TimeZones(unittest.TestCase):
    def test_pin(self):
        self.assertEqual({p.name for p in ASSETS.glob("*.res")}, FILES)
        pin = dict(line.split("=", 1) for line in (ASSETS / "pin.properties").read_text().splitlines())
        self.assertRegex(pin["revision"], r"^[0-9a-f]{40}$")
        self.assertRegex(pin["version"], r"^20[0-9]{2}[a-z]+$")
        self.assertGreaterEqual(pin["version"], "2026f")
        self.assertIn(pin["revision"], pin["source"])
        self.assertIn("/" + pin["version"] + "/44/le", pin["source"])
        self.assertIn("UNICODE LICENSE", (ASSETS / "LICENSE.txt").read_text())
        for name in FILES | {"LICENSE.txt"}:
            self.assertEqual(hashlib.sha256((ASSETS / name).read_bytes()).hexdigest(), pin[name])
        for name in FILES:
            self.assertEqual(zlib.crc32((ASSETS / name).read_bytes()), int(pin["crc32." + name]))
        self.assertIn(pin["version"].encode("utf-16-le"), (ASSETS / "zoneinfo64.res").read_bytes())
        subprocess.run([sys.executable, TOOL], check=True)

    def test_bad_input_does_not_pass_packaging(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "rules"
            shutil.copytree(ASSETS, root)
            for name in sorted(FILES):
                file = root / name
                original = file.read_bytes()
                for bad in (None, original[:-1] + bytes([original[-1] ^ 1])):
                    if bad is None:
                        file.unlink()
                    else:
                        file.write_bytes(bad)
                    result = subprocess.run([sys.executable, TOOL, "--check", root], capture_output=True, text=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(name, result.stderr)
                file.write_bytes(original)


if __name__ == "__main__":
    unittest.main()
