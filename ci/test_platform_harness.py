import hashlib
import importlib.util
import io
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zipfile


def load(filename):
    spec = importlib.util.spec_from_file_location(filename, Path(__file__).with_name(filename))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


runner = load("run-windows-arm-tests.py")
setup = load("setup-zig.py")


class WindowsArmHarnessTests(unittest.TestCase):
    def setUp(self):
        directory = self.enterContext(tempfile.TemporaryDirectory())
        self.bin = Path(directory)
        self.enterContext(patch.object(runner, "BIN", self.bin))
        self.command = self.enterContext(patch.object(runner.subprocess, "run"))
        for name in ("zdu.exe", "zdu-app-tests.exe", "zdu-lib-tests.exe"):
            self.write_pe(name, 0xAA64)

    def write_pe(self, name, machine):
        dos_header = b"MZ" + bytes(58) + (64).to_bytes(4, "little")
        (self.bin / name).write_bytes(dos_header + b"PE\0\0" + machine.to_bytes(2, "little"))

    def test_compiles_arm64_and_runs_both_native_test_suites(self):
        runner.main()
        commands = [call.args[0] for call in self.command.call_args_list]
        self.assertEqual(commands[0][:3], ["zig", "build", "test-binaries"])
        self.assertIn("-Dtarget=aarch64-windows", commands[0])
        self.assertEqual(commands[1:], [
            [str(self.bin / "zdu-app-tests.exe")], [str(self.bin / "zdu-lib-tests.exe")],
        ])
        self.assertTrue(all(call.kwargs["check"] for call in self.command.call_args_list))

    def test_rejects_x64_before_any_native_test_can_run_under_emulation(self):
        for name in ("zdu.exe", "zdu-app-tests.exe", "zdu-lib-tests.exe"):
            with self.subTest(name=name):
                self.command.reset_mock()
                self.write_pe(name, 0x8664)
                with self.assertRaisesRegex(SystemExit, f"{name} is not an ARM64"):
                    runner.main()
                self.assertEqual(self.command.call_count, 1)
                self.write_pe(name, 0xAA64)


class ZigToolchainTests(unittest.TestCase):
    def setUp(self):
        self.scratch = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.github_path = self.scratch / "github-path"
        self.enterContext(patch.dict(os.environ, {
            "RUNNER_OS": "Windows",
            "RUNNER_ARCH": "ARM64",
            "RUNNER_TEMP": str(self.scratch),
            "GITHUB_PATH": str(self.github_path),
        }))
        self.tool_dir = f"zig-x86_64-windows-{setup.VERSION}"
        buffer = io.BytesIO()
        with zipfile.ZipFile(buffer, "w") as archive:
            archive.writestr(f"{self.tool_dir}/zig.exe", b"fixture compiler")
        self.package = buffer.getvalue()
        self.enterContext(patch.dict(setup.CHECKSUMS, {
            "x86_64-windows": hashlib.sha256(self.package).hexdigest(),
        }))

    def test_download_timeout_falls_back_to_verified_x64_toolchain_on_windows_arm64(self):
        calls = []

        def download(args):
            calls.append(args)
            output = Path(args[args.index("--output") + 1])
            if len(calls) == 1:
                output.write_bytes(b"partial download")
                return subprocess.CompletedProcess(args, 28)
            output.write_bytes(self.package)
            return subprocess.CompletedProcess(args, 0)

        with patch.object(setup.subprocess, "run", side_effect=download):
            setup.main()

        self.assertEqual([call[-1] for call in calls], [
            f"{mirror}/{setup.VERSION}/{self.tool_dir}.zip" for mirror in setup.MIRRORS[:2]
        ])
        for args in calls:
            self.assertEqual(args[0], "curl.exe")
            self.assertGreater(int(args[args.index("--connect-timeout") + 1]), 0)
            self.assertGreater(int(args[args.index("--max-time") + 1]), 0)
        self.assertEqual((self.scratch / self.tool_dir / "zig.exe").read_bytes(), b"fixture compiler")
        self.assertEqual(self.github_path.read_text().strip(), str(self.scratch / self.tool_dir))

    def test_exhausting_the_mirrors_fails_without_exposing_a_compiler(self):
        result = subprocess.CompletedProcess([], 28)
        with patch.object(setup.subprocess, "run", return_value=result) as download:
            with self.assertRaisesRegex(SystemExit, "Could not download"):
                setup.main()
        self.assertEqual(download.call_count, len(setup.MIRRORS))
        self.assertFalse(self.github_path.exists())

    def test_checksum_mismatch_keeps_compiler_out_of_the_runner_path(self):
        def download(args):
            Path(args[args.index("--output") + 1]).write_bytes(self.package + b"changed")
            return subprocess.CompletedProcess(args, 0)

        with patch.object(setup.subprocess, "run", side_effect=download):
            with self.assertRaisesRegex(SystemExit, "Checksum mismatch"):
                setup.main()

        self.assertFalse((self.scratch / self.tool_dir).exists())
        self.assertFalse(self.github_path.exists())
