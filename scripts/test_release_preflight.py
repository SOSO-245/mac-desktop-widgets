"""离线预检回归。真实仓库只读，故障样本在内存构造。"""
import hashlib
import io
import json
import plistlib
import unittest
from unittest.mock import patch
import zipfile

import release_preflight as check


class PreflightTests(unittest.TestCase):
    slug = "api-usage"
    name = "api-usage-macos.zip"
    tag = "v2026.12.16-api2"

    def setUp(self):
        self.config = json.loads((check.ROOT / "projects/api-usage/Updater/config.json").read_bytes())
        self.xml = (check.ROOT / "updates/api-usage.xml").read_bytes()
        self.info = {
            "CFBundleIdentifier": "local.homeatlas.APIUsage",
            "CFBundleShortVersionString": "1.5.4", "CFBundleVersion": "20261216195624",
            "SUPublicEDKey": self.config["public_key"], "SUFeedURL": self.config["feed_url"],
            "SURequireSignedFeed": True, "SUVerifyUpdateBeforeExtraction": True,
        }
        self.asset = {
            "name": self.name, "browser_download_url": f"{check.DOWNLOAD}/{self.tag}/{self.name}",
            "state": "uploaded",
        }
        self.release = {"tag_name": self.tag, "assets": [self.asset], "draft": False,
                        "prerelease": False, "published_at": "2026-12-16T12:02:24Z"}

    def archive(self, **changes):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as file:
            file.writestr("Demo.app/Contents/Info.plist", plistlib.dumps(dict(self.info, **changes)))
        return data.getvalue()

    def test_checked_in_feeds_and_keys(self):
        for slug in check.IDS:
            config = json.loads((check.ROOT / f"projects/{slug}/Updater/config.json").read_bytes())
            check.read_feed(slug, config, (check.ROOT / f"updates/{slug}.xml").read_bytes())

    def test_feed_mutation_or_wrong_key(self):
        wrong = json.loads((check.ROOT / "projects/vpn-card/Updater/config.json").read_bytes())
        for xml, config in [(self.xml.replace(b"<title>", b"<Title>", 1), self.config),
                            (self.xml, dict(self.config, public_key=wrong["public_key"])),
                            (self.xml + b"junk", self.config)]:
            with self.assertRaises(ValueError):
                check.read_feed(self.slug, config, xml)

    def test_untrusted_enclosure(self):
        with patch.object(check, "verify"), self.assertRaisesRegex(ValueError, "地址"):
            check.read_feed(self.slug, self.config, self.xml.replace(b"github.com", b"foobar.com"))

    def test_zip_identity_and_update_checks(self):
        self.assertEqual(check.inspect_zip(self.slug, self.archive(), self.config), ("1.5.4", "20261216195624"))
        for field in self.info:
            with self.subTest(field=field), self.assertRaises(ValueError):
                check.inspect_zip(self.slug, self.archive(**{field: "invalid"}), self.config)

    def test_github_digest_and_length(self):
        data = self.archive()
        self.asset.update(size=len(data), digest="sha256:" + hashlib.sha256(data).hexdigest())
        index = check.index_releases([self.release])
        with patch.object(check, "fetch", return_value=data):
            check.package(self.slug, self.tag, index, {}, None, self.config)
            for field, wrong in [("size", 7), ("digest", ""), ("state", "new"), ("browser_download_url", "")]:
                with patch.dict(self.asset, {field: wrong}), self.assertRaises(ValueError):
                    check.package(self.slug, self.tag, index, {}, None, self.config)
            with self.assertRaisesRegex(ValueError, "验签失败"):
                check.package(self.slug, self.tag, index, {}, None, self.config,
                              {"length": len(data), check.NS + "edSignature": "A" * 86 + "=="})

    def test_release_filter_and_ambiguity(self):
        skip = [dict(self.release, draft=True), dict(self.release, prerelease=True),
                dict(self.release, assets=[{"name": "source.zip"}])]
        self.assertFalse(check.index_releases(skip))
        with self.assertRaisesRegex(ValueError, "重复"):
            check.index_releases([self.release] * 2)

    def test_no_offline_network_fallback(self):
        with patch.object(check, "fetch") as fetch, self.assertRaises(ValueError):
            self.asset.update(size=1)
            check.package(self.slug, self.tag, check.index_releases([self.release]), {}, True, self.config)
        fetch.assert_not_called()

    def test_no_downgrades_and_no_inferred_home_release(self):
        current = ("2.4.6", "20261105012558")
        self.assertEqual(check.compare(current, current, "2.4.7"), "已同步")
        self.assertEqual(check.compare(current, ("2.4.10", "20261210102558"), "2.4.10"), "待补签")
        for version, build in [("2.4.5", "20261210102558"), ("2.4.7", current[1]),
                               ("2.4.7", "20260101000000"), ("2.5.0", "20261210102558")]:
            with self.assertRaises(ValueError):
                check.compare(current, (version, build), "2.4.7")


if __name__ == "__main__":
    unittest.main()
