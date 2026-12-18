#!/usr/bin/env python3
"""Build with the x64 Zig driver and run the ARM64 Windows test executables."""
from pathlib import Path
import subprocess


BIN = Path("zig-out/bin")


def require_arm64_pe(path):
    with path.open("rb") as executable:
        dos_header = executable.read(64)
        if len(dos_header) != 64 or dos_header[:2] != b"MZ":
            raise SystemExit(f"{path} is missing a Windows executable header")
        executable.seek(int.from_bytes(dos_header[60:64], "little"))
        if executable.read(6) != b"PE\0\0\x64\xaa":
            raise SystemExit(f"{path} is not an ARM64 Windows executable")


def main():
    subprocess.run([
        "zig", "build", "test-binaries", "-Dfull-tests=true", "-Dtarget=aarch64-windows", "-j2", "--summary", "all",
    ], check=True)
    tests = [BIN / f"zdu-{suite}-tests.exe" for suite in ("app", "lib")]
    for executable in [BIN / "zdu.exe", *tests]:
        require_arm64_pe(executable)
    for executable in tests:
        subprocess.run([str(executable)], check=True)


if __name__ == "__main__":
    main()
