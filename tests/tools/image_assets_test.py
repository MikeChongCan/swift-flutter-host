"""python3 tests/tools/image_assets_test.py"""
import json, os, shutil, struct, subprocess, sys, tempfile, unittest, zlib

TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools", "image-assets")


def png(width, height):
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + b"\xff\0\0" * width) * height
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def jpeg(width, height, orientation=None):
    """Only the parts that have the size."""
    exif = b""
    if orientation:
        body = b"Exif\0\0MM\0*" + struct.pack(">IHHHIHHI", 8, 1, 0x0112, 3, 1, orientation, 0, 0)
        exif = b"\xff\xe1" + struct.pack(">H", len(body) + 2) + body
    return b"\xff\xd8" + exif + b"\xff\xc0" + struct.pack(">HBHHB", 11, 8, height, width, 1) + b"\x01\x11\0" + b"\xff\xd9"


class ImageAssets(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.folder)
        self.output = os.path.join(self.folder, "out")

    def add(self, name, images, files, properties=None):
        folder = os.path.join(self.folder, "A.xcassets", name + ".imageset")
        os.makedirs(folder)
        self.write(folder, {"images": images, "properties": properties or {}})
        for file, data in files.items(): open(os.path.join(folder, file), "wb").write(data)

    def write(self, folder, contents):
        with open(os.path.join(folder, "Contents.json"), "w") as file: json.dump(contents, file)

    def run_tool(self, code=0):
        result = subprocess.run([sys.executable, TOOL, os.path.join(self.folder, "A.xcassets"), self.output], capture_output=True, text=True)
        self.assertEqual(result.returncode, code, result.stderr)
        self.errors = result.stderr
        return json.load(open(os.path.join(self.output, "index.json")))["images"]

    def test_scales_and_template(self):
        self.add("Logo", [{"idiom": "universal", "scale": "1x"}, {"idiom": "universal", "scale": "2x", "filename": "a.png"},
                          {"idiom": "universal", "scale": "3x", "filename": "b.png"}], {"a.png": png(40, 20), "b.png": png(60, 30)},
                 {"template-rendering-intent": "template"})
        self.assertEqual(self.run_tool(), {"Logo": {"width": 20, "height": 10, "template": True, "files": {"2": "logo@2x.png", "3": "logo@3x.png"}}})
        self.assertTrue(os.path.exists(os.path.join(self.output, "logo@3x.png")))

    def test_names(self):
        one = [{"idiom": "universal", "filename": "a.png"}]
        for name in ("Plain/in", "Named/in", "sp ace", "sp_ace"): self.add(name, one, {"a.png": png(4, 4)})
        self.write(os.path.join(self.folder, "A.xcassets", "Named"), {"properties": {"provides-namespace": True}})
        images = self.run_tool()
        self.assertEqual(set(images), {"in", "Named/in", "sp ace", "sp_ace"})
        self.assertEqual(len({image["files"]["1"] for image in images.values()}), 4)

    def test_jpeg(self):
        self.add("wide", [{"idiom": "universal", "filename": "a.jpg"}], {"a.jpg": jpeg(30, 10)})
        self.add("turned", [{"idiom": "universal", "filename": "a.jpg"}], {"a.jpg": jpeg(30, 10, orientation=6)})
        images = self.run_tool()
        self.assertEqual([images["wide"]["width"], images["wide"]["height"]], [30, 10])
        self.assertEqual([images["turned"]["width"], images["turned"]["height"]], [10, 30])

    def test_what_is_left_out_is_named(self):
        dark = {"idiom": "universal", "filename": "d.png", "appearances": [{"appearance": "luminosity", "value": "dark"}]}
        self.add("night", [{"idiom": "universal", "filename": "a.png"}, dark], {"a.png": png(4, 4), "d.png": png(4, 4)})
        self.add("paper", [{"idiom": "universal", "filename": "a.pdf"}], {"a.pdf": b"%PDF"})
        self.add("gone", [{"idiom": "universal", "filename": "a.png"}], {})
        self.assertEqual(set(self.run_tool(code=2)), {"night"})
        for part in ("night: d.png is only for appearances", "paper: a.pdf", "gone: a.png does not exist"): self.assertIn(part, self.errors)

    def test_a_second_run_removes_only_its_own_files(self):
        self.add("a", [{"idiom": "universal", "filename": "a.png"}], {"a.png": png(4, 4)})
        self.run_tool()
        open(os.path.join(self.output, "mine.png"), "w").close()
        os.rename(os.path.join(self.folder, "A.xcassets", "a.imageset"), os.path.join(self.folder, "A.xcassets", "b.imageset"))
        self.assertEqual(set(self.run_tool()), {"b"})
        self.assertEqual(set(os.listdir(self.output)), {"b@1x.png", "index.json", "mine.png"})

    @unittest.skipUnless(shutil.which("rsvg-convert"), "needs rsvg-convert")
    def test_svg(self):
        svg = b'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="12"><rect width="24" height="12"/></svg>'
        self.add("v", [{"idiom": "universal", "filename": "a.svg"}], {"a.svg": svg})
        image = self.run_tool()["v"]
        self.assertEqual([image["width"], image["height"], sorted(image["files"])], [24, 12, ["1", "2", "3", "4"]])
        self.assertEqual(struct.unpack_from(">II", open(os.path.join(self.output, "v@3x.png"), "rb").read(), 16), (72, 36))


if __name__ == "__main__": unittest.main(warnings="ignore")
