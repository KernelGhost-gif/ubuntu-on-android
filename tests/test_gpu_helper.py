import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "gpu" / "udroid-gpu-host"


class GpuHostHelperTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.prefix = self.root / "prefix"
        self.home = self.root / "home"
        self.bin = self.root / "bin"
        (self.prefix / "bin").mkdir(parents=True)
        (self.prefix / "tmp").mkdir(parents=True)
        self.home.mkdir()
        self.bin.mkdir()
        self.pkg_log = self.root / "pkg.log"
        pkg = self.bin / "pkg"
        pkg.write_text(
            "#!/bin/sh\n"
            'printf "%s\\n" "$*" >> "$PKG_LOG"\n'
        )
        pkg.chmod(0o755)
        self.server = self.prefix / "bin" / "virgl_test_server_android"
        self.server.write_text(
            "#!/usr/bin/env python3\n"
            "import os, signal, socket, sys, time\n"
            'args = sys.argv\n'
            'socket_path = args[args.index("--socket-path") + 1]\n'
            'server_socket = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)\n'
            'server_socket.bind(socket_path)\n'
            'def stop(_signum, _frame):\n'
            '    server_socket.close()\n'
            '    os.unlink(socket_path)\n'
            '    raise SystemExit(0)\n'
            'signal.signal(signal.SIGTERM, stop)\n'
            'signal.signal(signal.SIGINT, stop)\n'
            'while True: time.sleep(0.1)\n'
        )
        self.server.chmod(0o755)
        self.env = {
            **os.environ,
            "PREFIX": str(self.prefix),
            "TERMUX_PREFIX": str(self.prefix),
            "HOME": str(self.home),
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "PKG_LOG": str(self.pkg_log),
            "XDG_STATE_HOME": str(self.home / ".local" / "state"),
        }

    def tearDown(self):
        pid_file = self.home / ".local" / "state" / "udroid-gpu" / "virgl.pid"
        if pid_file.exists():
            try:
                pid = int(pid_file.read_text().strip())
                os.kill(pid, 15)
            except (ProcessLookupError, ValueError):
                pass
        self.temp.cleanup()

    def run_helper(self, *args, check=True):
        return subprocess.run(
            ["bash", str(HELPER), *args],
            env=self.env,
            capture_output=True,
            text=True,
            timeout=15,
            check=check,
        )

    def test_install_enables_x11_repo_and_installs_virgl(self):
        result = self.run_helper("install")
        commands = self.pkg_log.read_text().splitlines()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("install -y x11-repo", commands)
        self.assertIn("update", commands)
        self.assertIn("install -y virglrenderer-android", commands)
        self.assertTrue((self.prefix / "bin" / "udroid-gpu-host").is_file())

    def test_start_status_and_stop_manage_the_helper_server(self):
        started = self.run_helper("start")
        self.assertIn("VirGL host started", started.stdout)
        status = self.run_helper("status")
        self.assertIn("VirGL host: running", status.stdout)
        self.assertIn("VirGL socket: ready", status.stdout)
        stopped = self.run_helper("stop")
        self.assertIn("VirGL host stopped", stopped.stdout)
        pid_file = self.home / ".local" / "state" / "udroid-gpu" / "virgl.pid"
        self.assertFalse(pid_file.exists())

    def test_run_sets_guest_gpu_mode(self):
        result = self.run_helper(
            "run", "--", "bash", "-c", 'printf "%s" "$UDROID_GPU"'
        )
        self.assertIn("VirGL host started", result.stdout)
        self.assertTrue(result.stdout.rstrip().endswith("virgl"))

    def test_shell_syntax_and_expansions(self):
        result = subprocess.run(
            ["bash", "-n", str(HELPER)], capture_output=True, text=True
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        helper_text = HELPER.read_text()
        patch_text = (ROOT / "gpu" / "patches" / "fs-manager-udroid.patch").read_text()
        self.assertNotIn(r"\${", helper_text)
        self.assertNotIn(r"\${", patch_text)
        self.assertIn('PREFIX_DIR="${PREFIX:-${TERMUX_PREFIX:-}}"', helper_text)
        self.assertIn('local gpu_backend="${UDROID_GPU:-auto}"', patch_text)
        self.assertEqual(patch_text.count("--whitelist-environment=GALLIUM_DRIVER"), 3)
        self.assertIn('VTEST_SOCKET_NAME=/tmp/.virgl_test', patch_text)
        self.assertIn('&& -S "$gpu_socket"', patch_text)
        self.assertIn('--no-fork --socket-path "$SOCKET"', helper_text)


if __name__ == "__main__":
    unittest.main()
