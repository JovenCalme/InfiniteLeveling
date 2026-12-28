import hashlib
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

import release as r


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(tmp.name)
        self.enterContext(patch.object(r, "environ", {
            "GITHUB_REPOSITORY": "example/InfiniteLeveling", "GITHUB_EVENT_NAME": "push",
            "GITHUB_REF_NAME": "v1.10.0", "GITHUB_REF_TYPE": "tag", "GITHUB_STEP_SUMMARY": "summary.md",
        }))
        r.git("init", "-q")
        r.git("config", "user.name", "Local test")
        r.git("config", "user.email", "test@example.invalid")
        r.git("config", "core.autocrlf", "false")
        Path("Media").mkdir()
        Path("Libs").mkdir()
        self.toc = (b"## Version: 1.9.0\r\nCore.lua\r\nData.lua\r\nHUD.lua\r\n"
                    b"InfiniteLeveling.lua\r\nLibs\\lib.lua\r\n## X-IL-Schema: 1\r\n")
        Path(r.TOC).write_bytes(self.toc)
        for name in ["Core.lua", "Data.lua", "HUD.lua", "InfiniteLeveling.lua",
                     "Libs/lib.lua", "Media/zh.ttf", "Media/arrow.blp", "README.md", "dev.lua"]:
            Path(name).write_bytes(b"fixture")
        r.git("add", ".")
        r.git("commit", "-qm", "Initial")
        r.git("tag", "v1.9.0")
        Path("HUD.lua").write_bytes(b"changed")
        r.git("commit", "-qam", "Improve the HUD", "-m",
              "Release-ZH: 放大进度条\nRelease-EN: Enlarge the XP bar")
        r.git("tag", "-a", "v1.10.0", "-m", "Local test")

    def test_tag_build(self):
        Path("Core.lua").write_bytes(b"uncommitted")
        r.build()
        stable = Path("dist/InfiniteLeveling.zip")
        versioned = Path("dist/InfiniteLeveling-1.10.0.zip")
        self.assertEqual(stable.read_bytes(), versioned.read_bytes())
        with zipfile.ZipFile(stable) as z:
            self.assertEqual(len(z.namelist()), 8)
            self.assertEqual(z.read("InfiniteLeveling/Core.lua"), b"fixture")
            self.assertEqual(z.read("InfiniteLeveling/" + r.TOC), self.toc.replace(b"1.9.0", b"1.10.0"))
            self.assertEqual(z.read("InfiniteLeveling/Libs/lib.lua"), b"fixture")
        notes = Path("dist/notes.md").read_text(encoding="utf-8")
        for text in ("放大进度条", "Enlarge the XP bar", "升级追踪", "Leveling HUD",
                     "v1.9.0...v1.10.0", hashlib.sha256(stable.read_bytes()).hexdigest()):
            self.assertIn(text, notes)
        self.assertEqual(Path(r.TOC).read_bytes(), self.toc)

    def test_merged_schema_and_malformed_headers(self):
        for header in (b"2", b"20", b"1junk", b"2\r\n## X-IL-Schema: 1"):
            with self.subTest(header=header):
                toc = self.toc.replace(b"Schema: 1", b"Schema: " + header)
                Path(r.TOC).write_bytes(toc)
                r.git("commit", "-qam", "Check packaged data schema")
                if header == b"2":
                    self.assertIn(b"## X-IL-Schema: 2", r.addon_files("v1.11.0")[r.TOC])
                else:
                    with self.assertRaisesRegex(ValueError, "TOC data"):
                        r.addon_files("v1.11.0")

    def test_invalid_inputs(self):
        for tag in ("v1.0.0-rc1", "v01.2.3", "v1.0", "v1.2.3/other"):
            with self.assertRaises(ValueError):
                r.version(tag)
        with patch.dict(r.environ, GITHUB_REF_NAME="v1.9.0"):
            with self.assertRaisesRegex(ValueError, "checkout"):
                r.build()
        r.git("rm", "-q", "HUD.lua")
        r.git("commit", "-qm", "Broken manifest")
        with self.assertRaisesRegex(ValueError, "HUD.lua"):
            r.addon_files("v1.11.0")

    def test_manual_build_never_publishes(self):
        with patch.dict(r.environ, GITHUB_EVENT_NAME="workflow_dispatch"), patch.object(r, "api") as api:
            r.build()
            with self.assertRaisesRegex(ValueError, "requires a tag push"):
                r.publish()
            api.assert_not_called()

    def test_generated_summary_without_trailers(self):
        Path("HUD.lua").write_bytes(b"third")
        r.git("commit", "-qam", "Show remaining XP")
        text = r.notes("v1.11.0", Path("addon.zip"), "test", "example/InfiniteLeveling")
        for phrase in ("升级追踪", "Leveling HUD", "Show remaining XP", "v1.10.0...v1.11.0"):
            self.assertIn(phrase, text)
        self.assertNotIn("Enlarge the XP bar", text)

    def test_draft_retry_and_no_overwrite(self):
        r.build()
        head = r.git("rev-parse", "HEAD")
        releases = [{"tag_name": "v2.0.0", "draft": False, "prerelease": False}]
        uploaded = []
        calls = []

        def api(path, method="GET", data=None, **kwargs):
            calls.append(method)
            if path.startswith("commits/"):
                return {"sha": head}
            if path.startswith("releases?"):
                return [releases]
            if method == "POST":
                releases.append(dict(data, id=17, assets=[]))
            if method == "DELETE":
                self.assertEqual(path, "releases/assets/99")
                releases[-1]["assets"].pop()
            if method == "PATCH":
                self.assertEqual(len(releases[-1]["assets"]), 2)
                self.assertEqual(data["make_latest"], "false")
                releases[-1].update(data, html_url="test release")
            return releases[-1]

        def upload(tag, files):
            for arg in files:
                file = Path(arg)
                uploaded.append(file.name)
                releases[-1]["assets"].append(dict(name=file.name, state="uploaded",
                    digest="sha256:" + hashlib.sha256(file.read_bytes()).hexdigest()))
                if len(uploaded) == 1:
                    raise ConnectionError("Interrupted after first upload")

        with patch.object(r, "api", api), patch.object(r, "upload", upload):
            with self.assertRaises(ConnectionError):
                r.publish()
            self.assertTrue(releases[-1]["draft"])
            releases[-1]["assets"].append(dict(id=99, state="starter", size=0, name=r.STABLE))
            r.publish()
            r.publish()
            self.assertEqual(calls.count("POST"), 1)
            self.assertEqual(calls.count("PATCH"), 1)
            self.assertEqual(uploaded, ["InfiniteLeveling-1.10.0.zip", r.STABLE])
            releases[-1]["draft"] = True
            releases[-1]["assets"][0]["digest"] = "bad"
            with self.assertRaisesRegex(ValueError, "Unverified"):
                r.publish()
