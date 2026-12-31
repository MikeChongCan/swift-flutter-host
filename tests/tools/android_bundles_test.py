"""Exercise the package asset path independently of the Android toolchain."""
import json
from pathlib import Path
import runpy
import tempfile
import unittest
import zipfile

bundles = runpy.run_path(str(Path(__file__).resolve().parents[2] / "tools/android-bundles.py"))


def resource(name):
    return {"guid": name, "name": name, "dependencies": [], "productTypeIdentifier": "com.apple.product-type.bundle"}


class BundlesTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.products = self.root / "out/Products/Release-android-aarch64"
        self.products.mkdir(parents=True)
        self.app = self.root / "app"
        self.folder = self.app / bundles["ASSETS"]
        self.apk = self.root / "app.apk"
        self.product = {"guid": "PACKAGE-PRODUCT:client", "productTypeIdentifier": "com.apple.product-type.library.dynamic",
                        "buildConfigurations": [{"buildSettings": {"PRODUCT_NAME": "client"}}],
                        "dependencies": [{"guid": "model"}]}
        self.model = {"guid": "model", "dependencies": [{"guid": "Guide_Library"},
                       {"guid": "Unrelated", "platformFilters": [{"platform": "windows"}]}]}
        self.plan()
        (self.products / "libclient.so").touch()
        self.table = "Guide_Library.bundle/fr.lproj/Accès.strings"
        (self.products / self.table).parent.mkdir(parents=True)
        (self.products / self.table).write_text("Plage", encoding="utf-8")
        for name in ("Stale", "Unrelated"):
            folder = self.products / (name + ".bundle")
            folder.mkdir()
            (folder / "Old.txt").touch()

    def plan(self):
        targets = [self.product, self.model, resource("Guide_Library"), resource("Unrelated")]
        (self.root / "manifest.pif").write_text(json.dumps([{"type": "target", "contents": t} for t in targets]))

    def archive(self):
        bundles["pack"](self.products, self.app)
        [archive] = self.folder.iterdir()
        return archive

    def test_only_live_bundles_and_reproducible_output(self):
        archive = self.archive()
        with zipfile.ZipFile(archive) as contents:
            self.assertEqual(contents.namelist(), [self.table])
            self.assertEqual(contents.read(self.table), b"Plage")
        (self.products / self.table).touch()
        self.assertEqual(archive, self.archive())
        (self.products / self.table).write_bytes(b"Entree")
        self.assertNotEqual(archive, self.archive())
        self.assertFalse(archive.exists())
        self.model["dependencies"] = []
        self.plan()
        bundles["pack"](self.products, self.app)
        self.assertEqual(list(self.folder.iterdir()), [])

    def test_verify_the_final_apk(self):
        archive = self.archive()
        asset = "assets/swift-host-bundles/" + archive.name
        for mode in ("missing", "outdated", "corrupt", "valid"):
            with self.subTest(mode=mode):
                with zipfile.ZipFile(self.apk, "w") as apk:
                    if mode == "outdated":
                        apk.write(archive, "assets/swift-host-bundles/old.zip")
                    elif mode == "corrupt":
                        apk.writestr(asset, b"changed")
                    elif mode == "valid":
                        apk.write(archive, asset)
                if mode == "valid":
                    bundles["verify"](self.app, self.apk)
                else:
                    with self.assertRaises(ValueError):
                        bundles["verify"](self.app, self.apk)

    def test_invalid_input_keeps_previous_archive_and_app_files(self):
        archive = self.archive()
        path = self.products / self.table
        path.unlink()
        with self.assertRaisesRegex(ValueError, "empty"):
            bundles["pack"](self.products, self.app)
        path.symlink_to(self.root / "manifest.pif")
        with self.assertRaisesRegex(ValueError, "unsupported"):
            bundles["pack"](self.products, self.app)
        self.assertTrue(archive.is_file())
        path.unlink()
        path.write_bytes(b"changed")
        other = self.folder / "unrelated.txt"
        other.write_bytes(b"untouched")
        with self.assertRaisesRegex(ValueError, "reserved"):
            bundles["pack"](self.products, self.app)
        self.assertEqual(other.read_bytes(), b"untouched")


if __name__ == "__main__":
    unittest.main()
