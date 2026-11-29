#!/usr/bin/env python3
"""Notarizes and staples a Developer ID-signed Greece.app or the final DMG, before the update
feed is signed. The release workflow calls it only when configure-signing.py enabled notarization.
"""
import argparse
import json
import os
import pathlib
import subprocess
import tempfile


def checked(args):
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode:
        raise SystemExit(f"Notarization step failed: {pathlib.Path(args[0]).name} {args[1]}. Check the Apple credentials and the signing setup.")
    return result.stdout


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("artifact", type=pathlib.Path)
    parser.add_argument("--identity", required=True)
    parser.add_argument("--kind", required=True, choices=["developer-id", "development"])
    args = parser.parse_args()
    path = args.artifact.resolve()
    if path.suffix not in (".app", ".dmg") or not path.exists() or args.kind != "developer-id" or args.identity == "-":
        raise SystemExit("Only a Developer ID-signed app or DMG can be notarized")
    names = ("APPLE_NOTARY_PRIVATE_KEY", "APPLE_NOTARY_KEY_ID", "APPLE_NOTARY_ISSUER_ID")
    if any(not os.environ.get(name) for name in names):
        raise SystemExit("Missing App Store Connect notarization credentials")
    with tempfile.TemporaryDirectory(prefix="greece-notary-") as directory:
        root = pathlib.Path(directory)
        key = root / "AuthKey.p8"
        key.write_text(os.environ["APPLE_NOTARY_PRIVATE_KEY"])
        key.chmod(0o600)
        upload = path
        if path.suffix == ".app":
            upload = root / "Greece.zip"
            checked(["codesign", "--verify", "--deep", "--strict", str(path)])
            checked(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(path), str(upload)])
        result = json.loads(checked(["xcrun", "notarytool", "submit", str(upload), "--key", str(key),
                                    "--key-id", os.environ["APPLE_NOTARY_KEY_ID"], "--issuer", os.environ["APPLE_NOTARY_ISSUER_ID"],
                                    "--wait", "--timeout", "20m", "--output-format", "json"]))
        if result.get("status") != "Accepted":
            raise SystemExit("Apple did not accept this artifact. Submission ID: " + str(result.get("id", "unavailable")))
        checked(["xcrun", "stapler", "staple", str(path)])
        checked(["xcrun", "stapler", "validate", str(path)])
        if path.suffix == ".app":
            checked(["spctl", "--assess", "--type", "execute", "--verbose", str(path)])
    print("Apple accepted the artifact; its stapled ticket is valid.")


if __name__ == "__main__":
    main()
