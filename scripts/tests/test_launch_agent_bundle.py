"""Exercise Windows installer staging without modifying a real installation."""

import base64
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
FILES = (
    "linux-x86_64/hollow-agent",
    "linux-aarch64/hollow-agent",
    "windows-x86_64/hollow-agent.exe",
    "SHA256SUMS",
)
CLI_FILES = ("linux-x86_64/hollow-cli", "linux-aarch64/hollow-cli", "SHA256SUMS")


class LaunchAgentBundleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        shutil.copyfile(ROOT / "launch.sh", self.root / "launch.sh")
        (self.root / "scripts").mkdir()
        shutil.copyfile(ROOT / "scripts/restart-hollow.ps1", self.root / "scripts/restart-hollow.ps1")
        (self.root / "src/lua").mkdir(parents=True)
        (self.root / "src/lua/core.lua").write_text("-- fixture\n")
        (self.root / "conf").mkdir()
        (self.root / "conf/init.lua").write_text("-- fixture\n")
        (self.root / "zig-out/bin").mkdir(parents=True)
        for name in ("hollow.exe", "hollow-native.exe", "hollow-cli.exe", "lua.dll"):
            (self.root / "zig-out/bin" / name).write_bytes(b"fixture exe")
        self.bundle = self.root / "zig-out/agents"
        for name in FILES:
            path = self.bundle / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())
        self.cli_bundle = self.root / "zig-out/cli"
        for name in CLI_FILES:
            path = self.cli_bundle / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())
        tools = self.root / "tools"
        tools.mkdir()
        wslpath = tools / "wslpath"
        wslpath.write_text('#!/bin/sh\nprintf "%s\\n" "$HOLLOW_TEST_INSTALL_DIR"\n')
        wslpath.chmod(0o755)
        # Never invoke the real Windows helper, even when running under WSL.
        powershell = tools / "powershell.exe"
        powershell.write_text(
            '#!/bin/sh\nprintf "%s\\n" "$@" >> "$HOLLOW_TEST_POWERSHELL_LOG"\n'
            'exit "$HOLLOW_TEST_CLOSE_STATUS"\n'
        )
        powershell.chmod(0o755)
        self.powershell_log = self.root / "powershell.log"
        self.install = self.root / "installed app"
        self.env = {
            **os.environ,
            "PATH": str(tools) + os.pathsep + os.environ["PATH"],
            "HOLLOW_TEST_INSTALL_DIR": str(self.install),
            "HOLLOW_TEST_POWERSHELL_LOG": str(self.powershell_log),
            "HOLLOW_TEST_CLOSE_STATUS": "3",
        }

    def launch(self):
        return subprocess.run(
            ["bash", str(self.root / "launch.sh"), "--no-build", "--install", "--build-only"],
            env=self.env, text=True, capture_output=True, timeout=10,
        )

    def test_installs_complete_agent_bundle_beside_executable(self):
        result = self.launch()
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in FILES:
            self.assertEqual((self.install / "agents" / name).read_bytes(), name.encode())
        for name in CLI_FILES:
            self.assertEqual((self.install / "cli" / name).read_bytes(), name.encode())
        self.assertTrue((self.install / "hollow-cli.exe").is_file())
        self.assertTrue((self.install / "hollow-native.exe").is_file())
        self.assertTrue((self.install / "lua.dll").is_file())
        self.assertFalse((self.install / "hollow-gui.exe").exists())
        self.assertTrue((self.install / "src/lua/core.lua").is_file())

    def test_does_not_install_obsolete_gui_launcher(self):
        for name in ("hollow-gui.exe", "hollow-gui.pdb"):
            (self.root / "zig-out/bin" / name).write_bytes(b"old build")
        result = self.launch()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.install / "hollow-gui.exe").exists())
        self.assertFalse((self.install / "hollow-gui.pdb").exists())

    def test_install_uses_staged_close_helper(self):
        result = self.launch()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        args = self.powershell_log.read_text().splitlines()
        self.assertEqual(args[:3], ["-NoProfile", "-NonInteractive", "-EncodedCommand"])
        script = base64.b64decode(args[3]).decode("utf-16-le")
        self.assertIn((ROOT / "scripts/restart-hollow.ps1").read_text().rstrip("\n"), script)
        self.assertIn("-Action 'Close'", script)
        self.assertEqual(len(args), 4, "no restart when no installed GUI was running")

    def test_close_failure_cancels_install_before_overwriting(self):
        self.install.mkdir()
        previous = self.install / "hollow-native.exe"
        previous.write_bytes(b"previous executable")
        self.env["HOLLOW_TEST_CLOSE_STATUS"] = "1"
        result = self.launch()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("installation cancelled", result.stdout)
        self.assertEqual(previous.read_bytes(), b"previous executable")

    def test_missing_bundle_fails_before_overwriting_installation(self):
        self.install.mkdir()
        previous = self.install / "hollow-native.exe"
        previous.write_bytes(b"previous executable")
        for name in FILES:
            with self.subTest(missing=name):
                path = self.bundle / name
                contents = path.read_bytes()
                path.unlink()
                try:
                    result = self.launch()
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("missing agent bundle file " + name, result.stderr)
                    self.assertIn("zig build -Dtarget=x86_64-windows-gnu", result.stderr)
                    self.assertEqual(previous.read_bytes(), b"previous executable")
                finally:
                    path.write_bytes(contents)

    def test_missing_cli_bundle_fails_before_overwriting_installation(self):
        self.install.mkdir()
        previous = self.install / "hollow-cli.exe"
        previous.write_bytes(b"previous cli")
        for name in CLI_FILES:
            with self.subTest(missing=name):
                path = self.cli_bundle / name
                contents = path.read_bytes()
                path.unlink()
                try:
                    result = self.launch()
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("missing CLI bundle file " + name, result.stderr)
                    self.assertIn("zig build cli-all", result.stderr)
                    self.assertEqual(previous.read_bytes(), b"previous cli")
                finally:
                    path.write_bytes(contents)


if __name__ == "__main__":
    unittest.main()
