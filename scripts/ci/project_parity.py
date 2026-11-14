#!/usr/bin/env python3
"""Compare XcodeGen output with checked-in project files without touching source."""

import argparse
import difflib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[2]
PROJECT = Path("SundeeFundeeApp/SundeeFundee.xcodeproj")


def generate(root, destination):
    """Mirror source layout so generated relative paths do not depend on /tmp."""
    mirror = destination / root.name
    ignored = shutil.ignore_patterns(".build", ".swiftpm", "build", "*.xcodeproj",
                                    "fastlane", "metadata", "*.ipa", "__pycache__")
    for name in ("SundeeFundee", "SundeeFundeeApp"):
        shutil.copytree(root / name, mirror / name, ignore=ignored)
    subprocess.run(["xcodegen", "--spec", str(mirror / "SundeeFundeeApp/project.yml")],
                   check=True, capture_output=True, text=True)
    return mirror / PROJECT


def check(root, generated):
    checked = root / PROJECT
    paths = {Path("project.pbxproj")}
    for base in (checked, generated):
        paths.update(p.relative_to(base) for p in (base / "xcshareddata/xcschemes").glob("*.xcscheme"))
    changed = []
    for relative in sorted(paths):
        old = checked / relative
        new = generated / relative
        before = old.read_text() if old.exists() else ""
        after = new.read_text() if new.exists() else ""
        if before != after:
            changed.append(relative)
            print("".join(difflib.unified_diff(
                before.splitlines(keepends=True), after.splitlines(keepends=True),
                fromfile=f"checked-in/{relative}", tofile=f"generated/{relative}")), end="")
    if changed:
        print("::error::Xcode project drift: " + ", ".join(map(str, changed)), file=sys.stderr)
        print("Run pinned XcodeGen in SundeeFundeeApp and review the generated diff. "
              "Moved/added tests must be included; do not overwrite unrelated scheme edits.",
              file=sys.stderr)
        return 1
    print("Xcode project and shared schemes match pinned XcodeGen output.")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--write-project", action="store_true",
                        help="Update only project.pbxproj; never overwrite shared schemes.")
    args = parser.parse_args()
    root = args.root.resolve()
    config = json.loads((root / ".ci-toolchain.json").read_text())
    version = subprocess.check_output(["xcodegen", "--version"], text=True).strip()
    if version != f"Version: {config['xcodegen_version']}":
        raise RuntimeError(f"Expected XcodeGen {config['xcodegen_version']}, got {version}.")
    with tempfile.TemporaryDirectory(prefix="sf-project-parity-", dir=os.environ.get("TMPDIR")) as directory:
        generated = generate(root, Path(directory))
        if args.write_project:
            shutil.copyfile(generated / "project.pbxproj", root / PROJECT / "project.pbxproj")
            print("Updated project.pbxproj only. Shared schemes were not touched.")
            return 0
        return check(root, generated)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, OSError, subprocess.CalledProcessError) as error:
        print(f"::error::Project parity check failed: {error}", file=sys.stderr)
        if isinstance(error, subprocess.CalledProcessError):
            print(error.stdout or "", file=sys.stderr)
            print(error.stderr or "", file=sys.stderr)
        sys.exit(1)
