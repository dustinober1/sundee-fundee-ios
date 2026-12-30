#!/usr/bin/env python3
"""Select an installed CI Xcode and install a checksum-pinned XcodeGen."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import urllib.request
import zipfile


ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["select-xcode", "install-xcodegen"])
    args = parser.parse_args()
    config = json.loads((ROOT / ".ci-toolchain.json").read_text())
    if args.action == "select-xcode":
        developer = Path(f"/Applications/Xcode_{config['xcode_version']}.app/Contents/Developer")
        if not developer.is_dir():
            raise RuntimeError(f"Pinned Xcode is missing: {developer}. Install it or use the pinned CI runner.")
        env = dict(os.environ, DEVELOPER_DIR=str(developer))
        version = subprocess.check_output(["xcodebuild", "-version"], env=env, text=True).strip()
        expected = f"Xcode {config['xcode_version']}\nBuild version {config['xcode_build']}"
        if version != expected:
            raise RuntimeError(f"Toolchain mismatch: expected {expected!r}, got {version!r}.")
        print(version)
        with open(os.environ["GITHUB_ENV"], "a") as output:
            output.write(f"DEVELOPER_DIR={developer}\n")
        return

    destination = Path(os.environ["RUNNER_TEMP"]) / "xcodegen-pinned"
    destination.mkdir(parents=True, exist_ok=True)
    archive = destination / "xcodegen.zip"
    urllib.request.urlretrieve(config["xcodegen_url"], archive)
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    if digest != config["xcodegen_sha256"]:
        raise RuntimeError(f"XcodeGen checksum mismatch: {digest}. Refusing to execute downloaded code.")
    with zipfile.ZipFile(archive) as bundle:
        bundle.extractall(destination)
    binaries = [p for p in destination.rglob("xcodegen") if p.is_file()]
    if len(binaries) != 1:
        raise RuntimeError(f"Expected one XcodeGen binary, found {binaries}.")
    binary = binaries[0]
    binary.chmod(0o755)
    version = subprocess.check_output([str(binary), "--version"], text=True).strip()
    if version != f"Version: {config['xcodegen_version']}":
        raise RuntimeError(f"XcodeGen version mismatch: {version}.")
    print(version)
    with open(os.environ["GITHUB_PATH"], "a") as output:
        output.write(f"{binary.parent}\n")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        print(f"::error::{error}", file=sys.stderr)
        sys.exit(1)
