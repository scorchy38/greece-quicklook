#!/usr/bin/env python3
"""Writes the signed Sparkle appcast for a release: one item for this version's DMG.

The DMG is signed with Sparkle's EdDSA key: SPARKLE_PRIVATE_KEY in CI, or the dedicated Keychain
account on the release Mac. The key is piped to Sparkle, never passed as an argument or logged.
The signature is then verified against the public key inside the app being shipped, so a
mismatched secret fails the release instead of shipping an update nobody can install.

    scripts/make-appcast.py --app Greece.app --dmg Greece.dmg --tag v1.2.0 \\
        --sign-tool Sparkle/bin/sign_update --output appcast.xml [--notes notes.html]
"""
import argparse
import datetime
import os
import pathlib
import plistlib
import subprocess
import xml.etree.ElementTree as ET
from urllib.parse import quote

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)
REPOSITORY = "https://github.com/scorchy38/greece-quicklook"
KEYCHAIN_ACCOUNT = "com.scorchy.greece.updates"


def appcast(info, url, length, signature, published, notes=None):
    root = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = "Greece updates"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = "Greece " + info["CFBundleShortVersionString"]
    ET.SubElement(item, "pubDate").text = published
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = info["CFBundleVersion"]
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = info["CFBundleShortVersionString"]
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = info.get("LSMinimumSystemVersion", "14.0")
    ET.SubElement(item, "link").text = REPOSITORY + "/releases"
    if notes:
        # The release's notes as GitHub renders them; Sparkle shows them in its update window.
        ET.SubElement(item, "description").text = notes
    ET.SubElement(item, "enclosure", {"url": url, "length": str(length), "type": "application/octet-stream",
                                      f"{{{SPARKLE}}}edSignature": signature})
    ET.indent(root)
    return ET.tostring(root, encoding="utf-8", xml_declaration=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", type=pathlib.Path, required=True)
    parser.add_argument("--dmg", type=pathlib.Path, required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--sign-tool", required=True)
    parser.add_argument("--output", type=pathlib.Path, required=True)
    parser.add_argument("--notes", type=pathlib.Path)
    args = parser.parse_args()
    info = plistlib.loads((args.app / "Contents/Info.plist").read_bytes())
    if not info.get("SUPublicEDKey"):
        raise SystemExit("The app has no trusted update public key (SUPublicEDKey)")
    env = dict(os.environ)
    private_key = env.pop("SPARKLE_PRIVATE_KEY", "")
    if private_key:
        options, secret = ["--ed-key-file", "-"], private_key.encode()
    else:
        options, secret = ["--account", KEYCHAIN_ACCOUNT], None
    signature = subprocess.run([args.sign_tool, *options, "-p", str(args.dmg)], input=secret,
                               capture_output=True, check=True, env=env).stdout.decode().strip()
    # Verify against the public key embedded in this exact app, not just the signing identity.
    verifier = pathlib.Path(__file__).with_name("verify-update.swift")
    subprocess.run(["swift", str(verifier), info["SUPublicEDKey"], signature, str(args.dmg)], check=True, env=env)
    url = f"{REPOSITORY}/releases/download/{quote(args.tag, safe='')}/{quote(args.dmg.name)}"
    published = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S %z")
    notes = args.notes.read_text().strip() if args.notes and args.notes.exists() else None
    args.output.write_bytes(appcast(info, url, args.dmg.stat().st_size, signature, published, notes or None))
    print(f"Verified signed update feed for Greece {info['CFBundleShortVersionString']} ({info['CFBundleVersion']})")


if __name__ == "__main__":
    main()
