"""Check the dependency boundary with actual Git trees, including platform-specific edits."""
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
products = runpy.run_path(str(ROOT / ".github/actions/compiled/products.py"))


class ProductTests(unittest.TestCase):
    def test_corrupt_or_wrong_layer_is_discarded(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp) / "layer"
            seal = Path(temp) / "seal"
            env = Path(temp) / "env"
            with patch.dict(os.environ, {"GITHUB_ENV": str(env)}):
                for case in ("valid", "modified", "wrong-key", "partial"):
                    folder.mkdir(exist_ok=True)
                    file = folder / "object"
                    file.write_bytes(b"compiled")
                    seal.write_text(products["digest"](folder, "old" if case == "wrong-key" else "current"))
                    if case == "modified":
                        file.write_bytes(b"corrupt")
                    env.write_text("")
                    products["verify"](folder, "current", seal, case != "partial", "BASE")
                    self.assertEqual(file.exists(), case == "valid")
                    self.assertEqual("BASE_HIT=true" in env.read_text(), case == "valid")

    def test_check_and_release_keys_never_mix(self):
        with patch.dict(os.environ, {"ImageOS": "windows", "ImageVersion": "42", "RUNNER_ARCH": "X64"}):
            def keys(event):
                os.environ["GITHUB_EVENT_NAME"] = event
                return products["keys"]("prebuilt-windows")
            self.assertEqual(keys("workflow_dispatch"), keys("pull_request"))
            for check, release in zip(keys("pull_request"), keys("push")):
                self.assertNotEqual(check, release)

    def test_layer_invalidation(self):
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, {
            "ImageOS": "linux", "ImageVersion": "42", "RUNNER_ARCH": "X64",
        }):
            old = Path.cwd()
            self.addCleanup(os.chdir, old)
            os.chdir(directory)
            subprocess.run(["git", "init", "-q"], check=True)

            def snapshot(name):
                file = Path(name)
                file.parent.mkdir(exist_ok=True, parents=True)
                file.write_text("test input")
                subprocess.run(["git", "add", "--", name], check=True)
                tree = subprocess.check_output(["git", "write-tree"], text=True).strip()
                return [products["keys"](job, tree) for job in ("prebuilt-android", "prebuilt-windows")]

            initial = snapshot("README.md")
            self.assertEqual(initial, snapshot("tools/publish-release"))
            backend = snapshot("Sources/FlutterBackend/Backend.swift")
            core = snapshot("engine/Sources/_SwiftUICore/Core/ViewGraph.swift")
            for before, after in ((initial, backend), (backend, core)):
                for (base, full), (new_base, new_full) in zip(before, after):
                    self.assertEqual(base, new_base)
                    self.assertNotEqual(full, new_full)
            for name in ["engine/Sources/SwiftUIGraph/Graph.swift", "engine/Sources/Combine/Subject.swift",
                         "engine/Sources/SwiftUIMacros/Macro.swift", "tools/prebuilt-modules/Package.resolved",
                         "engine/Package.swift", "cli/versions.env"]:
                changed = snapshot(name)
                for (base, full), (new_base, new_full) in zip(core, changed):
                    self.assertNotEqual(base, new_base, name)
                    self.assertNotEqual(full, new_full, name)
                core = changed
            rust = snapshot("hostnet/rust/src/lib.rs")
            self.assertEqual(core[0], rust[0])
            self.assertNotEqual(core[1][0], rust[1][0])
            self.assertNotEqual(core[1][1], rust[1][1])
            compiler = snapshot(".github/actions/setup-windows/ccache.py")
            self.assertEqual(rust[0], compiler[0])
            self.assertNotEqual(rust[1][0], compiler[1][0])
            self.assertNotEqual(rust[1][1], compiler[1][1])
            foundation = snapshot("tools/android-foundation-links.json")
            self.assertNotEqual(compiler[0][1], foundation[0][1])
            guard = snapshot("tools/android-link.py")
            self.assertEqual(foundation[0][0], guard[0][0])
            self.assertNotEqual(foundation[0][1], guard[0][1])
            self.assertEqual(foundation[1], guard[1])
            os.chdir(old)


if __name__ == "__main__":
    unittest.main()
