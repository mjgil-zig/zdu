#!/usr/bin/env python3
"""Install the pinned Zig host compiler on GitHub Actions runners."""
import hashlib
import os
from pathlib import Path
import subprocess
import tarfile
import zipfile

VERSION = "0.16.0"
CHECKSUMS = {
    "x86_64-linux": "70e49664a74374b48b51e6f3fdfbf437f6395d42509050588bd49abe52ba3d00",
    "aarch64-linux": "ea4b09bfb22ec6f6c6ceac57ab63efb6b46e17ab08d21f69f3a48b38e1534f17",
    "x86_64-macos": "0387557ed1877bc6a2e1802c8391953baddba76081876301c522f52977b52ba7",
    "aarch64-macos": "b23d70deaa879b5c2d486ed3316f7eaa53e84acf6fc9cc747de152450d401489",
    "x86_64-windows": "68659eb5f1e4eb1437a722f1dd889c5a322c9954607f5edcf337bc3684a75a7e",
}
MIRRORS = (
    "https://pkg.alexrp.com/zig",
    "https://ziglang.org/download",
    "https://zigmirror.hryx.net/zig",
)


def main():
    operating_system = {"Linux": "linux", "macOS": "macos", "Windows": "windows"}[os.environ["RUNNER_OS"]]
    architecture = {"X64": "x86_64", "ARM64": "aarch64"}[os.environ["RUNNER_ARCH"]]
    # Zig's x64 build driver runs under emulation on Windows ARM64. The
    # workflow targets ARM64 explicitly and executes its test binaries natively.
    host = f"{'x86_64' if operating_system == 'windows' else architecture}-{operating_system}"
    name = f"zig-{host}-{VERSION}"
    suffix = ".zip" if operating_system == "windows" else ".tar.xz"
    scratch = Path(os.environ["RUNNER_TEMP"])
    asset = scratch / (name + suffix)
    curl = "curl.exe" if operating_system == "windows" else "curl"
    for mirror in MIRRORS:
        print(f"Downloading {asset.name} from {mirror}", flush=True)
        download = subprocess.run([
            curl, "--fail", "--silent", "--show-error", "--location", "--connect-timeout", "10",
            "--max-time", "90", "--output", str(asset), f"{mirror}/{VERSION}/{asset.name}",
        ])
        if download.returncode:
            continue
        with asset.open("rb") as package:
            if hashlib.file_digest(package, "sha256").hexdigest() != CHECKSUMS[host]:
                raise SystemExit(f"Checksum mismatch for {asset.name}")
        break
    else:
        raise SystemExit(f"Could not download {asset.name} from any configured mirror")
    if operating_system == "windows":
        with zipfile.ZipFile(asset) as package:
            package.extractall(scratch)
    else:
        with tarfile.open(asset) as package:
            package.extractall(scratch, filter="data")
    asset.unlink()
    with open(os.environ["GITHUB_PATH"], "a", encoding="utf-8") as path:
        print(scratch / name, file=path)


if __name__ == "__main__":
    main()
