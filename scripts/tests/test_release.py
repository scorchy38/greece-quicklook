"""Guardrails for the release scripts: they refuse to ship a build that couldn't work, and never
touch a keychain, Apple's notary service or a signing key when their inputs are wrong."""
import base64
import importlib.util
import json
import os
import pathlib
import plistlib
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
SIGNING = {"MACOS_CERTIFICATE_P12_BASE64": "c3ludGhldGlj", "MACOS_CERTIFICATE_PASSWORD": "synthetic", "APPLE_TEAM_ID": "ABCDE12345"}
NOTARY = {"APPLE_NOTARY_KEY_ID": "synthetic", "APPLE_NOTARY_ISSUER_ID": "synthetic", "APPLE_NOTARY_PRIVATE_KEY": "synthetic"}


def module(filename):
    spec = importlib.util.spec_from_file_location(filename.replace("-", "_").removesuffix(".py"), ROOT / "scripts" / filename)
    value = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(value)
    return value


class SigningTests(unittest.TestCase):
    def test_missing_certificate_stops_the_release_instead_of_signing_ad_hoc(self):
        signing = module("configure-signing.py")
        with patch.dict(os.environ, {"GITHUB_OUTPUT": os.devnull}, clear=True), patch.object(signing, "run") as run:
            with self.assertRaisesRegex(SystemExit, "Missing signing secrets: MACOS_CERTIFICATE_P12_BASE64, "
                                                    "MACOS_CERTIFICATE_PASSWORD, APPLE_TEAM_ID.*App Group"):
                signing.main()
            run.assert_not_called()

    def test_malformed_team_is_rejected_before_any_keychain_work(self):
        signing = module("configure-signing.py")
        with patch.dict(os.environ, {**SIGNING, "APPLE_TEAM_ID": "team"}, clear=True), patch.object(signing, "run") as run:
            with self.assertRaisesRegex(SystemExit, "ten-character"):
                signing.main()
            run.assert_not_called()

    def test_partial_notary_credentials_are_an_error_not_a_silent_skip(self):
        signing = module("configure-signing.py")
        with patch.dict(os.environ, {**SIGNING, "APPLE_NOTARY_KEY_ID": "synthetic"}, clear=True), patch.object(signing, "run") as run:
            with self.assertRaisesRegex(SystemExit, "only some are set"):
                signing.main()
            run.assert_not_called()


class NotarizationTests(unittest.TestCase):
    def test_development_signed_artifacts_are_never_submitted(self):
        notarize = module("notarize.py")
        with tempfile.TemporaryDirectory() as directory:
            app = pathlib.Path(directory) / "Greece.app"
            app.mkdir()
            arguments = ["notarize", str(app), "--identity", "0" * 40, "--kind", "development"]
            with patch("sys.argv", arguments), patch.dict(os.environ, NOTARY, clear=True), patch.object(notarize, "checked") as checked:
                with self.assertRaisesRegex(SystemExit, "Developer ID"):
                    notarize.main()
                checked.assert_not_called()

    def test_rejected_submission_is_never_stapled_or_assessed(self):
        notarize = module("notarize.py")
        calls = []

        def checked(args):
            calls.append(args)
            return json.dumps({"status": "Invalid", "id": "synthetic"}) if args[:3] == ["xcrun", "notarytool", "submit"] else ""

        with tempfile.TemporaryDirectory() as directory:
            dmg = pathlib.Path(directory) / "Greece.dmg"
            dmg.write_bytes(b"synthetic")
            arguments = ["notarize", str(dmg), "--identity", "0" * 40, "--kind", "developer-id"]
            with patch("sys.argv", arguments), patch.dict(os.environ, NOTARY, clear=True), patch.object(notarize, "checked", side_effect=checked):
                with self.assertRaisesRegex(SystemExit, "did not accept"):
                    notarize.main()
        self.assertFalse(any("stapler" in args or "spctl" in args for args in calls))


class AppcastTests(unittest.TestCase):
    INFO = {"CFBundleShortVersionString": "1.2.0", "CFBundleVersion": "1042.1", "LSMinimumSystemVersion": "15.0"}

    def test_feed_describes_the_signed_disk_image(self):
        appcast = module("make-appcast.py")
        url = "https://github.com/scorchy38/greece-quicklook/releases/download/v1.2.0/Greece.dmg"
        root = ET.fromstring(appcast.appcast(self.INFO, url, 4096, "c2lnbmF0dXJl", "Tue, 24 Nov 2026 10:00:00 +0000",
                                             "<h2>New</h2><p>Faster &amp; nicer</p>"))
        item = root.find("channel/item")
        self.assertEqual(item.findtext("title"), "Greece 1.2.0")
        self.assertEqual(item.findtext(SPARKLE + "version"), "1042.1")
        self.assertEqual(item.findtext(SPARKLE + "shortVersionString"), "1.2.0")
        self.assertEqual(item.findtext(SPARKLE + "minimumSystemVersion"), "15.0")
        self.assertEqual(item.findtext("description"), "<h2>New</h2><p>Faster &amp; nicer</p>")
        enclosure = item.find("enclosure")
        self.assertEqual(enclosure.get("url"), url)
        self.assertEqual(enclosure.get("length"), "4096")
        self.assertEqual(enclosure.get(SPARKLE + "edSignature"), "c2lnbmF0dXJl")

    def test_feed_without_notes_has_no_empty_description(self):
        appcast = module("make-appcast.py")
        root = ET.fromstring(appcast.appcast(self.INFO, "https://example.invalid/Greece.dmg", 1, "c2ln", "now"))
        self.assertIsNone(root.find("channel/item/description"))

    def test_app_without_a_public_key_is_refused_before_signing(self):
        appcast = module("make-appcast.py")
        with tempfile.TemporaryDirectory() as directory:
            app = pathlib.Path(directory) / "Greece.app"
            (app / "Contents").mkdir(parents=True)
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps(self.INFO))
            arguments = ["make-appcast", "--app", str(app), "--dmg", str(app), "--tag", "v1.2.0",
                         "--sign-tool", "/usr/bin/false", "--output", str(pathlib.Path(directory) / "appcast.xml")]
            with patch("sys.argv", arguments), patch.object(appcast.subprocess, "run") as run:
                with self.assertRaisesRegex(SystemExit, "SUPublicEDKey"):
                    appcast.main()
                run.assert_not_called()

    def test_the_shipping_app_trusts_a_well_formed_key_and_feed(self):
        info = plistlib.loads((ROOT / "Greece/App/Info.plist").read_bytes())
        self.assertEqual(len(base64.b64decode(info["SUPublicEDKey"])), 32)
        self.assertEqual(info["SUFeedURL"], "https://github.com/scorchy38/greece-quicklook/releases/latest/download/appcast.xml")
        self.assertTrue(info["SUVerifyUpdateBeforeExtraction"])


class PackagingTests(unittest.TestCase):
    def test_ad_hoc_app_is_not_packaged(self):
        with tempfile.TemporaryDirectory() as directory:
            app = pathlib.Path(directory) / "Greece.app"
            (app / "Contents/MacOS").mkdir(parents=True)
            (app / "Contents/Info.plist").write_bytes(plistlib.dumps(
                {"CFBundleExecutable": "Greece", "CFBundleIdentifier": "com.scorchy.greece.synthetic", "CFBundlePackageType": "APPL"}))
            executable = app / "Contents/MacOS/Greece"
            executable.write_bytes(pathlib.Path("/usr/bin/true").read_bytes())
            executable.chmod(0o755)
            subprocess.run(["codesign", "--force", "--sign", "-", str(app)], check=True, capture_output=True)
            result = subprocess.run([str(ROOT / "scripts/package-dmg.sh"), str(app), str(pathlib.Path(directory) / "Greece.dmg"), "-"],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("ad-hoc", result.stderr)
            self.assertFalse((pathlib.Path(directory) / "Greece.dmg").exists())


if __name__ == "__main__":
    unittest.main()
