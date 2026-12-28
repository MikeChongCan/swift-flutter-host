"""Exercise the phone helper with recorded adb output and temporary artifacts."""

from importlib.machinery import SourceFileLoader
import importlib.util
import io
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[2]
loader = SourceFileLoader("dev_android_phone", str(ROOT / "tools/dev-android-phone"))
spec = importlib.util.spec_from_loader(loader.name, loader)
dev = importlib.util.module_from_spec(spec)
loader.exec_module(dev)


class PhoneDeploy(unittest.TestCase):
    def test_apk_requires_the_verified_artifact(self):
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / "app-debug.apk"
            apk.write_bytes(b"apk")
            digest = dev.sha256(apk)
            apk.with_suffix(".apk.sha256").write_text(digest + "\n", encoding="ascii")
            self.assertEqual(dev.verified_apk(apk), digest)
            apk.write_bytes(b"different")
            with self.assertRaises(dev.DeployError):
                dev.verified_apk(apk)

    def test_matching_device_apk_skips_install(self):
        phone = dev.Phone("todo")
        digest = "a" * 64
        with mock.patch.object(dev, "shell") as shell, mock.patch.object(dev, "adb") as adb:
            shell.side_effect = [
                subprocess.CompletedProcess([], 0, "package:/data/app/base.apk\n", ""),
                subprocess.CompletedProcess([], 0, f"{digest}  /data/app/base.apk\n", ""),
            ]
            with mock.patch("sys.stdout", new=io.StringIO()):
                phone.install(Path("app-debug.apk"), digest)
            adb.assert_not_called()
            shell.assert_has_calls([
                mock.call("pm", "path", "dev.swifthost.examples.todo.speed", check=False),
                mock.call("run-as", "dev.swifthost.examples.todo.speed", "sha256sum", "/data/app/base.apk"),
            ])

    def test_mismatched_transfer_preserves_previous_override(self):
        phone = dev.Phone("gate0")
        staged = dev.DEV_FOLDER + "/transfer.temporary"
        with tempfile.TemporaryDirectory() as folder:
            lib = Path(folder) / "libgate0.so"
            lib.write_bytes(b"library")
            with mock.patch.object(dev, "shell"), mock.patch.object(phone, "run_as") as run_as:
                run_as.side_effect = [None, mock.Mock(stdout=staged), None,
                                      mock.Mock(stdout=f"{'0' * 64}  {staged}"), None]
                with self.assertRaisesRegex(dev.DeployError, "Transferred"):
                    phone.stage_library(lib, dev.sha256(lib))
                self.assertEqual([call.args[0] for call in run_as.call_args_list], ["mkdir", "mktemp", "sh", "sha256sum", "rm"])

    def test_load_requires_matching_java_and_dart_paths(self):
        suffix = "/dev.gate.gate0.speed/files/swift-host-dev/libgate0.so"
        path = "/data/user/0" + suffix
        output = (f"I/SwiftHostDev( 5282): Java loaded {path}\n"
                  f"I/GATE    ( 5282): SwiftHostDev Dart loaded {path}\n")
        with mock.patch.object(dev, "adb", return_value=mock.Mock(stdout=output)) as adb:
            lines = dev.Phone.log("12-28 13:01:03.000", "5282")
            self.assertIn("--pid=5282", adb.call_args.args)
        self.assertTrue(dev.same_library(lines, suffix))
        self.assertFalse(dev.same_library(lines[:1], suffix))
        self.assertFalse(dev.same_library([lines[0], ("GATE", "SwiftHostDev Dart loaded /wrong")], suffix))

    def test_gate_requires_all_debug_restart_verdicts_and_matching_done_count(self):
        names = sorted(dev.RESTART_CHECKS)
        info = "GATE G0 info build=debug device=phone sdk=36"
        done = f"GATE G0 DONE {len(names)}/{len(names)}"
        checks = [f"GATE G0 {name} PASS first" for name in names]
        first = dev.verdict([info, *checks, done])
        self.assertEqual(first, dev.verdict([info, *(line.replace("first", "second") for line in checks), done]))
        self.assertNotEqual(first, dev.verdict([info, *reversed(checks), done]))
        incomplete_runs = ([info, *checks], [info, *checks[1:], done], [*checks, done],
                           [info, *checks[1:], f"GATE G0 DONE {len(names) - 1}/{len(names) - 1}"])
        for lines in incomplete_runs:
            with self.subTest(lines=lines), self.assertRaises(dev.DeployError):
                dev.verdict(lines)


if __name__ == "__main__":
    unittest.main()
