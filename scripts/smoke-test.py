#!/usr/bin/env python3
"""Checks an archived Greece.app before it's packaged:

1. Every piece of code inside (the app, GreeceKit, Sparkle and its helpers, the nine extensions)
   is signed by the release team with the hardened runtime. The extensions' App Group only opens
   to code signed by its team, so one ad-hoc or foreign piece breaks previews; notarization later
   rejects any executable without the runtime.
2. The real executable launches (dyld, the framework, library validation under the hardened
   runtime), draws a Finder thumbnail of a bundled sample, and renders a Markdown preview
   through WebKit with the bundled web assets.

    scripts/smoke-test.py path/to/Greece.app --team TEAMID
"""
import argparse
import pathlib
import re
import subprocess
import sys
import tempfile


MACH_O = {bytes.fromhex(magic) for magic in ("feedface", "feedfacf", "cefaedfe", "cffaedfe", "cafebabe", "bebafeca")}


def signature(path):
    """(team, hardened runtime) for a piece of code, as codesign reports them."""
    details = subprocess.run(["codesign", "-dvv", str(path)], capture_output=True, text=True).stderr
    team = re.search(r"^TeamIdentifier=(\S+)$", details, re.M)
    flags = re.search(r"^CodeDirectory .*flags=0x[0-9a-f]+\(([^)]*)\)", details, re.M)
    return (team.group(1) if team else None), bool(flags and "runtime" in flags.group(1).split(","))


def code_in(app):
    """Every Mach-O file in the bundle: executables, helpers, libraries."""
    for path in sorted(app.rglob("*")):
        if path.is_file() and not path.is_symlink():
            with path.open("rb") as file:
                if file.read(4) in MACH_O:
                    yield path


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=pathlib.Path)
    parser.add_argument("--team", required=True)
    args = parser.parse_args()
    app = args.app.resolve()

    extensions = sorted((app / "Contents/PlugIns").glob("*.appex"))
    if len(extensions) < 9:
        raise SystemExit(f"Expected Greece's nine extensions, found {len(extensions)}")
    if not (app / "Contents/Frameworks/Sparkle.framework").is_dir():
        raise SystemExit("Sparkle.framework is missing, so the app couldn't update itself")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
    pieces = list(code_in(app))
    problems = []
    for piece in pieces:
        team, runtime = signature(piece)
        if team != args.team or not runtime:
            problems.append(f"{piece.relative_to(app)} (team {team}, {'hardened' if runtime else 'no hardened'} runtime)")
    if problems:
        raise SystemExit(f"Not signed by team {args.team} with the hardened runtime:\n  " + "\n  ".join(problems))

    samples = app / "Contents/Frameworks/GreeceKit.framework/Resources/Samples"
    executable = str(app / "Contents/MacOS/Greece")
    try:
        with tempfile.TemporaryDirectory(prefix="greece-smoke-") as directory:
            thumbnail = pathlib.Path(directory) / "thumbnail.png"
            result = subprocess.run([executable, "--thumbnail", str(samples / "Lighthouse.swift"), str(thumbnail), "--size", "256"],
                                    capture_output=True, text=True, timeout=60)
            if result.returncode != 0 or not thumbnail.exists() or thumbnail.stat().st_size < 1024 or "badge" not in result.stdout:
                print(result.stderr[-4000:], file=sys.stderr)
                raise SystemExit(f"The archived app couldn't draw a thumbnail (exit {result.returncode})")
            preview = pathlib.Path(directory) / "preview.png"
            result = subprocess.run([executable, "--render", str(samples / "Welcome.md"), str(preview)],
                                    capture_output=True, text=True, timeout=120)
            # A blank or failed page is a few kilobytes; the rendered sample is a couple of hundred.
            if result.returncode != 0 or not preview.exists() or preview.stat().st_size < 50_000:
                print(result.stderr[-4000:], file=sys.stderr)
                raise SystemExit(f"The archived app couldn't render a Markdown preview (exit {result.returncode})")
    finally:
        # Launching the app registers its extensions with macOS; don't leave them competing with
        # an installed copy when this runs on a developer's Mac (act).
        for extension in extensions:
            subprocess.run(["pluginkit", "-r", str(extension)], capture_output=True)
    print(f"Signed by {args.team} with the hardened runtime throughout ({len(pieces)} executables); the archived app launched, drew a thumbnail and rendered a preview.")


if __name__ == "__main__":
    main()
