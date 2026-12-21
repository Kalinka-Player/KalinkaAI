"""Check the paths browsers request from an unpacked kalinka-web release."""

from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = (
    "version.json",
    "main.dart.js",
    "main.dart.mjs",
    "main.dart.wasm",
    "canvaskit/canvaskit.js",
    "canvaskit/canvaskit.wasm",
    "canvaskit/skwasm.js",
    "canvaskit/skwasm.wasm",
    "assets/FontManifest.json",
    "assets/fonts/player.ttf",
)


class WebDebTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        for name in ("scripts/build_web_deb.sh", "packaging/web/debian/control"):
            (self.root / name).parent.mkdir(parents=True)
            shutil.copy(ROOT / name, self.root / name)
        # Package tests should never reach the network.
        sources = self.root / "scripts/gen_file_wasm.sh"
        sources.write_text(
            '#!/bin/sh\nset -eu\ntest "$1" = --sources\nmkdir -p "$2"\ntouch "$2/ffmpeg.tar.xz"\n'
        )
        sources.chmod(0o755)
        (self.root / "pubspec.yaml").write_text("version: 1.0.0+1\n")
        self.web = self.root / "build/web"
        shutil.copytree(ROOT / "web", self.web)
        for name in RUNTIME:
            (self.web / name).parent.mkdir(parents=True, exist_ok=True)
            (self.web / name).write_text(name)

    def package(self):
        subprocess.run(
            ["bash", "scripts/build_web_deb.sh", "--no-build"],
            cwd=self.root,
            check=True,
            stdout=subprocess.DEVNULL,
        )
        out = Path(tempfile.mkdtemp(dir=self.root))
        deb = self.root / "build/deb/kalinka-web_1.0.0_all.deb"
        subprocess.run(["dpkg-deb", "-x", deb, out], check=True)
        web = out / "usr/share/kalinka-web"
        self.assertIn("flutter_bootstrap.js?v=", (web / "index.html").read_text())
        loader = (web / "flutter_bootstrap.js").read_text()
        self.assertIn("entrypointBaseUrl: bundle.href", loader)
        self.assertIn("assetBase: bundle.href", loader)
        self.assertIn('canvasKitBaseUrl: new URL("canvaskit/", bundle)', loader)
        match = re.search(r'const bundle = new URL\("([^"]+)"', loader)
        self.assertIsNotNone(match)
        path = match[1]
        self.assertTrue(path.endswith("/"))
        self.assertNotEqual(path, "./")
        return web, web / path

    def test_file_changes_invalidate_the_whole_bundle(self):
        _, previous = self.package()
        for name in (
            "version.json",
            "main.dart.wasm",
            "canvaskit/canvaskit.js",
            "assets/fonts/player.ttf",
        ):
            with self.subTest(name=name):
                (self.web / name).write_text("updated")
                _, current = self.package()
                self.assertNotEqual(previous.name, current.name)
                previous = current

    def test_versioned_files_and_legacy_paths_survive_packaging(self):
        web, bundle = self.package()
        for name in RUNTIME:
            self.assertEqual(
                (bundle / name).read_bytes(), (self.web / name).read_bytes()
            )

        for name in ("main.dart.js", "main.dart.mjs"):
            self.assertIn("location.reload()", (web / name).read_text())
        self.assertIn("await new Promise", (web / "main.dart.mjs").read_text())
        self.assertNotIn("await", (web / "main.dart.js").read_text())
        self.assertEqual((web / "main.dart.wasm").read_text(), "main.dart.wasm")
        self.assertTrue((web / "canvaskit/skwasm.wasm").is_file())
        self.assertTrue((web / "activate.html").is_file())
        self.assertTrue((web / "audio/source/ffmpeg.tar.xz").is_file())
        for name in (
            "audio/files.js",
            "audio/files.wasm",
            "cue/worker.js",
            "cue/decoder.js",
            "cue/decoder.wasm",
            "dsd/dsd_worker.js",
            "dsd/kalinka_dsd.js",
            "dsd/kalinka_dsd.wasm",
        ):
            self.assertEqual((web / name).read_bytes(), (self.web / name).read_bytes())


if __name__ == "__main__":
    unittest.main()
