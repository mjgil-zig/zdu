#!/usr/bin/env python3
"""Package and smoke-test a native release binary."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import zipfile


def smoke(executable, tag):
    reported = subprocess.check_output([str(executable), "--version"], text=True).strip()
    if reported != "zdu " + tag.removeprefix("v"):
        raise SystemExit(f"{executable} reports {reported!r}, expected {tag}")
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        (root / "payload.txt").write_bytes(b"release smoke test")
        result = subprocess.check_output(
            [str(executable), "--no-tui", "--summarize", "--format", "json", str(root)], text=True)
        report = json.loads(result)
        if report["total_files"] != 1 or report["total_size"] <= 0:
            raise SystemExit(f"Unexpected scan result: {report}")


def main():
    binary, name, tag = sys.argv[1:]
    binary = Path(binary)
    dist = Path("dist")
    dist.mkdir(exist_ok=True)
    asset = dist / name
    if name.endswith(".zip"):
        with zipfile.ZipFile(asset, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.write(binary, binary.name)
    elif name.endswith(".tar.gz"):
        with tarfile.open(asset, "w:gz") as archive:
            archive.add(binary, binary.name)
    else:
        raise SystemExit(f"Unsupported archive format: {name}")

    with tempfile.TemporaryDirectory() as directory:
        executable = Path(directory) / binary.name
        if name.endswith(".zip"):
            with zipfile.ZipFile(asset) as archive:
                executable.write_bytes(archive.read(binary.name))
        else:
            with tarfile.open(asset) as archive:
                with archive.extractfile(binary.name) as packaged:
                    executable.write_bytes(packaged.read())
            executable.chmod(0o755)
        smoke(executable, tag)

    digest = hashlib.sha256(asset.read_bytes()).hexdigest()
    (dist / (name + ".sha256")).write_text(f"{digest}  {name}\n", encoding="ascii")


if __name__ == "__main__":
    main()
