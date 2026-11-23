#!/usr/bin/env python3
"""Sets up code signing for a release build in an ephemeral keychain; never exports keys.

Greece is always team-signed. Its sandboxed Quick Look extensions share settings through an App
Group that macOS only opens to code signed by the group's team, so an ad-hoc build can't show a
single preview: without a certificate this stops with the reason instead of shipping that build.

Secrets (GitHub Actions, or act's secret file):
  MACOS_CERTIFICATE_P12_BASE64  the signing identity (Apple Development now, Developer ID later)
  MACOS_CERTIFICATE_PASSWORD    its export password
  APPLE_TEAM_ID                 the team the certificate must belong to (the App Group's prefix)
  APPLE_NOTARY_KEY_ID, APPLE_NOTARY_ISSUER_ID, APPLE_NOTARY_PRIVATE_KEY
                                App Store Connect API key; notarization runs only with a Developer
                                ID certificate and all three of these.

Writes identity, team, kind, notarize, keychain to $GITHUB_OUTPUT.
"""
import base64
import os
import pathlib
import re
import secrets
import subprocess
import tempfile

REQUIRED = ["MACOS_CERTIFICATE_P12_BASE64", "MACOS_CERTIFICATE_PASSWORD", "APPLE_TEAM_ID"]
NOTARY = ["APPLE_NOTARY_KEY_ID", "APPLE_NOTARY_ISSUER_ID", "APPLE_NOTARY_PRIVATE_KEY"]


def run(args, input=None):
    result = subprocess.run(args, capture_output=True, text=True, input=input)
    if result.returncode:
        raise SystemExit(f"Signing setup failed in `{args[0]} {args[1] if len(args) > 1 else ''}`; check the certificate secrets.")
    return result.stdout


def certificate_team(keychain, identity_hash):
    """The certificate's organizational unit: the team ID Apple issued it to."""
    pem = run(["security", "find-certificate", "-a", "-Z", "-p", str(keychain)])
    blocks = re.findall(r"SHA-1 hash: ([0-9A-F]{40})\n(-----BEGIN CERTIFICATE-----.+?-----END CERTIFICATE-----)", pem, re.S)
    for digest, block in blocks:
        if digest == identity_hash:
            subject = run(["openssl", "x509", "-noout", "-subject", "-nameopt", "multiline"], input=block)
            match = re.search(r"organizationalUnitName\s*=\s*([A-Z0-9]{10})", subject)
            return match.group(1) if match else None
    return None


def main():
    missing = [name for name in REQUIRED if not os.environ.get(name)]
    if missing:
        raise SystemExit("Missing signing secrets: " + ", ".join(missing) + ". Greece's extensions share settings "
                         "through an App Group that only team-signed code can open, so it can't ship ad-hoc.")
    team = os.environ["APPLE_TEAM_ID"]
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise SystemExit("APPLE_TEAM_ID must be a ten-character team identifier")
    notary = [name for name in NOTARY if os.environ.get(name)]
    if notary and len(notary) != len(NOTARY):
        raise SystemExit("Notarization needs all of " + ", ".join(NOTARY) + "; only some are set")

    directory = pathlib.Path(os.environ.get("RUNNER_TEMP") or tempfile.mkdtemp(prefix="greece-signing-"))
    keychain = directory / "greece-signing.keychain-db"
    certificate = directory / "greece-signing.p12"
    password = secrets.token_urlsafe(32)
    try:
        certificate.write_bytes(base64.b64decode(os.environ["MACOS_CERTIFICATE_P12_BASE64"], validate=True))
        certificate.chmod(0o600)
        run(["security", "create-keychain", "-p", password, str(keychain)])
        run(["security", "set-keychain-settings", "-lut", "21600", str(keychain)])
        run(["security", "unlock-keychain", "-p", password, str(keychain)])
        run(["security", "import", str(certificate), "-P", os.environ["MACOS_CERTIFICATE_PASSWORD"],
             "-k", str(keychain), "-T", "/usr/bin/codesign", "-T", "/usr/bin/security"])
        run(["security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s", "-k", password, str(keychain)])
        listed = run(["security", "list-keychains", "-d", "user"])
        paths = [path for path in re.findall(r'"([^"]+)"', listed) if path != str(keychain)]
        run(["security", "list-keychains", "-d", "user", "-s", str(keychain), *paths])
        identities = re.findall(r'([0-9A-F]{40}) "((?:Apple Development|Developer ID Application)[^"\n]*)"',
                                run(["security", "find-identity", "-v", "-p", "codesigning", str(keychain)]))
        if len(identities) != 1:
            raise SystemExit("The certificate secret must hold exactly one valid Apple Development or Developer ID Application identity")
        identity, name = identities[0]
        if certificate_team(keychain, identity) != team:
            raise SystemExit("The certificate doesn't belong to APPLE_TEAM_ID, so the App Group wouldn't open")
    finally:
        certificate.unlink(missing_ok=True)

    developer_id = name.startswith("Developer ID Application")
    notarize = developer_id and bool(notary)
    outputs = {"identity": identity, "team": team, "kind": "developer-id" if developer_id else "development",
               "notarize": "true" if notarize else "false", "keychain": str(keychain)}
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        for key, value in outputs.items():
            output.write(f"{key}={value}\n")
    if notarize:
        print("Signing with a Developer ID; the app and the disk image will be notarized.")
    elif developer_id:
        print("Signing with a Developer ID; notarization is off until the App Store Connect key is set.")
    else:
        print("Signing with an Apple Development certificate; installs need Open Anyway until a Developer ID is set.")


if __name__ == "__main__":
    main()
