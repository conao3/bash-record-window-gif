#!/usr/bin/env python3
"""Exercise argument handling and file publication without an X server."""

import ast
import errno
import os
import pty
import select
import signal
import time
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "record-window-gif.sh"

# Each recording starts several mock processes. Keep their startup cheap even
# on busy runners so the timeouts still catch a stalled recorder.
MOCK = """
import os
import sys

def write_output(data):
    with open(sys.argv[-1], "wb") as output:
        output.write(data)

name = os.path.basename(sys.argv[0])
args = sys.argv[1:]
with open(os.environ["CALLS"], "a", encoding="utf-8") as log:
    log.write(repr([name, *args]) + "\\n")

if name == "ffmpeg":
    if "-devices" in args:
        if os.environ.get("NO_X11GRAB") != "1":
            print(" D  x11grab         X11 screen capture")
        print("x" * 131072)
        sys.exit(0)
    if "x11grab" in args:
        if os.environ.get("CAPTURE_FAIL") == "1":
            sys.exit(19)
        if os.environ.get("CAPTURE_EMPTY") == "1":
            sys.exit(0)
        write_output(b"mock capture")
        if os.environ.get("WAIT_FOR_STOP") == "1":
            import signal
            import time
            signal.signal(signal.SIGTERM, lambda *_: sys.exit(255))
            print("mock capture ready", flush=True)
            while True:
                time.sleep(0.05)
    elif "-vf" in args:
        write_output(b"mock palette")
    elif "-lavfi" in args:
        write_output(b"mock gif")
        if os.environ.get("ENCODE_FAIL") == "1":
            sys.exit(20)
    else:
        sys.exit(99)
elif name == "xwininfo":
    print('xwininfo: Window id: 0x123 "Width: 640 Height: 480"')
    print("  Absolute upper-left X:  -20")
    print("  Absolute upper-left Y:  30")
    print("  Width: 640")
    print("  Height: 480")
elif name == "slop":
    if os.environ.get("CANCEL") == "1":
        sys.exit(7)
    print(os.environ.get("GEOMETRY", "10 12 320 240"))
elif name == "gifsicle":
    write_output(b"optimized gif")
    if os.environ.get("OPTIMIZE_FAIL") == "1":
        sys.exit(21)
elif name == "nix":
    sys.exit(25)
"""


class RecorderTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="gif-tests-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.calls = self.root / "calls.log"
        self.env = {
            "PATH": str(self.bin),
            "DISPLAY": ":test",
            "XDG_SESSION_TYPE": "x11",
            "TMPDIR": str(self.root),
            "CALLS": str(self.calls),
        }
        for name in ("bash", "awk", "cat", "date", "grep", "mktemp", "mv", "rm", "sleep", "dirname", "basename", "env"):
            executable = shutil.which(name)
            self.assertIsNotNone(executable, name)
            (self.bin / name).symlink_to(executable)
        for name in ("ffmpeg", "xwininfo", "slop", "gifsicle", "nix"):
            path = self.bin / name
            path.write_text(f"#!{sys.executable} -S\n" + MOCK, encoding="utf-8")
            path.chmod(0o755)

    def run_script(self, *args, **env):
        return subprocess.run(
            [str(self.bin / "bash"), str(SCRIPT), *args],
            cwd=self.root,
            env={**self.env, **env},
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=10,
            start_new_session=True,
            check=False,
        )

    def trace(self):
        if not self.calls.exists():
            return []
        return [ast.literal_eval(line) for line in self.calls.read_text().splitlines()]

    def assert_clean(self):
        self.assertEqual(list(self.root.glob("*record-window-gif.*")), [])

    def test_help_needs_no_display_or_tools(self):
        result = self.run_script("--help", DISPLAY="")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("--delay SEC", result.stdout)
        self.assertEqual(self.trace(), [])

    def test_bad_arguments_fail_before_dependencies(self):
        for args, expected in (
            (("--fps",), "missing value"),
            (("--fps", ""), "missing value"),
            (("--fps", "0.000"), "--fps"),
            (("--fps", "1;2"), "--fps"),
            (("--duration", "-1"), "--duration"),
            (("--speed", "2e3"), "--speed"),
            (("--scale", "0"), "--scale"),
            (("--delay", "3601"), "--delay"),
            (("--delay", "1.5"), "--delay"),
            (("--output", "file.webm"), ".gif"),
            (("--output", "missing/file.gif"), "output directory"),
            (("--unknown",), "unknown option"),
        ):
            with self.subTest(args=args):
                result = self.run_script(*args)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(expected, result.stderr)
        self.assertEqual(self.trace(), [])

    def test_session_checks_before_capture(self):
        self.assertIn("DISPLAY", self.run_script("--duration", "1", DISPLAY="").stderr)
        self.assertIn("supports X11 only", self.run_script(XDG_SESSION_TYPE="wayland").stderr)
        self.assertIn("controlling terminal", self.run_script().stderr)
        self.assertEqual(self.trace(), [])

    def test_window_defaults_and_preset_options(self):
        result = self.run_script(
            "--duration", "0.5", "--delay", "0000", "--fps", "12.5",
            "--speed", "2", "--scale", "160", "--hide-cursor",
            terminal_fd="77",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.trace()
        self.assertIn(["xwininfo", "-frame"], calls)
        capture = next(args for args in calls if "x11grab" in args)
        self.assertIn("640x480", capture)
        self.assertIn(":test+-20,30", capture)
        self.assertIn("12.5", capture)
        self.assertIn("0.5", capture)
        self.assertEqual(capture[capture.index("-draw_mouse") + 1], "0")
        self.assertTrue(any("scale=160:" in arg for args in calls for arg in args))
        self.assertNotIn("starts in", result.stderr)
        self.assertNotIn("press q", result.stderr)
        self.assertEqual((self.root / "screencast.gif").read_bytes(), b"mock gif")
        self.assert_clean()

    def test_no_frame_and_dash_prefixed_output(self):
        result = self.run_script("--no-frame", "--duration", "1", "--delay", "0",
                                 "--output", "-a file.gif")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["xwininfo"], self.trace())
        self.assertTrue((self.root / "-a file.gif").is_file())
        self.assert_clean()

    def test_root_geometry(self):
        result = self.run_script("--root", "--duration", "1", "--delay", "0")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["xwininfo", "-root"], self.trace())
        self.assertTrue(any(":test+0,0" in args for args in self.trace()))

    def test_rectangle_needs_only_slop_and_can_optimize(self):
        (self.bin / "xwininfo").unlink()
        (self.root / "file with spaces.gif").write_bytes(b"old gif")
        result = self.run_script("--rectangle", "--optimize", "--duration", "1", "--delay", "0",
                                 "--output", "file with spaces.gif")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(["slop", "-f", "%x %y %w %h"], self.trace())
        self.assertTrue(any(":test+10,12" in args for args in self.trace()))
        self.assertEqual((self.root / "file with spaces.gif").read_bytes(), b"optimized gif")
        self.assert_clean()

    def test_geometry_rejection_and_cancellation(self):
        for env, message in (
            ({"CANCEL": "1"}, "selection failed or was canceled"),
            ({"GEOMETRY": "1 2 0 4"}, "failed to determine capture geometry"),
            ({"GEOMETRY": "1 2 3 4\n5"}, "failed to determine capture geometry"),
        ):
            with self.subTest(env=env):
                result = self.run_script("--rectangle", "--duration", "1", "--delay", "0", **env)
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(message, result.stderr)
        self.assertFalse(any("x11grab" in args for args in self.trace()))
        self.assert_clean()

    def test_failed_mktemp_preserves_inherited_directory(self):
        unrelated = self.root / "unrelated"
        unrelated.mkdir()
        result = self.run_script(
            "--duration", "1", "--delay", "0", "--rectangle",
            TMPDIR=str(self.root / "missing"), output_tmpdir=str(unrelated),
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("mktemp", result.stderr)
        self.assertTrue(unrelated.is_dir())
        self.assert_clean()

    def test_capture_encode_or_optimize_failure_preserves_output(self):
        output = self.root / "screencast.gif"
        output.write_bytes(b"old gif")
        for env, expected in (
            ({"CAPTURE_FAIL": "1"}, 19),
            ({"CAPTURE_EMPTY": "1"}, 1),
            ({"ENCODE_FAIL": "1"}, 20),
            ({"OPTIMIZE_FAIL": "1"}, 21),
        ):
            with self.subTest(env=env):
                result = self.run_script("--duration", "1", "--delay", "0", "--optimize", **env)
                self.assertEqual(result.returncode, expected, result.stderr)
                self.assertEqual(output.read_bytes(), b"old gif")
                self.assert_clean()

    def test_q_stops_and_keeps_partial_capture(self):
        pid, terminal = pty.fork()
        if pid == 0:
            os.chdir(self.root)
            bash = str(self.bin / "bash")
            os.execve(
                bash,
                [bash, str(SCRIPT), "--delay", "0"],
                {**self.env, "WAIT_FOR_STOP": "1"},
            )
        output = b""
        requested = False
        waited = False
        try:
            deadline = time.monotonic() + 8
            while time.monotonic() < deadline:
                ready, _, _ = select.select([terminal], [], [], 0.1)
                if ready:
                    try:
                        chunk = os.read(terminal, 4096)
                    except OSError as error:
                        # Linux PTYs report EIO after the slave is closed.
                        if error.errno != errno.EIO:
                            raise
                        chunk = b""
                    output += chunk
                    if b"mock capture ready" in output and not requested:
                        os.write(terminal, b"q")
                        requested = True
                stopped, status = os.waitpid(pid, os.WNOHANG)
                if stopped:
                    waited = True
                    self.assertEqual(os.waitstatus_to_exitcode(status), 0, output)
                    break
            self.assertTrue(waited, output)
            self.assertTrue(requested, output)
        finally:
            if not waited:
                os.killpg(pid, signal.SIGKILL)
                os.waitpid(pid, 0)
            os.close(terminal)
        self.assertEqual((self.root / "screencast.gif").read_bytes(), b"mock gif")
        self.assert_clean()

    def test_symlink_output_is_rejected(self):
        target = self.root / "target"
        target.write_bytes(b"untouched")
        (self.root / "screencast.gif").symlink_to(target)
        result = self.run_script("--duration", "1", "--delay", "0")
        self.assertIn("not a regular file", result.stderr)
        self.assertEqual(target.read_bytes(), b"untouched")
        self.assertEqual(self.trace(), [])

    def test_nix_fallback_uses_only_requested_capture_tools(self):
        (self.bin / "slop").unlink()
        (self.bin / "gifsicle").unlink()
        result = self.run_script("--rectangle", "--optimize", "--duration", "1", "--delay", "0",
                                 "--output", "a b.gif")
        self.assertEqual(result.returncode, 25, result.stderr)
        cmd = self.trace()[-1]
        self.assertEqual(cmd[:5], ["nix", "shell", "nixpkgs#ffmpeg-full", "nixpkgs#slop",
                                   "nixpkgs#gifsicle"])
        self.assertIn("RECORD_WINDOW_GIF_IN_NIX_SHELL=1", cmd)
        self.assertEqual(cmd[-2:], ["--output", "a b.gif"])
        self.assertNotIn("nixpkgs#xwininfo", cmd)

    def test_missing_x11grab_does_not_retry_inside_nix(self):
        result = self.run_script("--duration", "1", "--delay", "0",
                                 NO_X11GRAB="1", RECORD_WINDOW_GIF_IN_NIX_SHELL="1")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("does not provide x11grab", result.stderr)
        self.assertIn("still unavailable inside nix shell", result.stderr)
        self.assertEqual(self.trace(), [["ffmpeg", "-hide_banner", "-devices"]])

    def test_missing_nix_has_clear_diagnostic(self):
        (self.bin / "ffmpeg").unlink()
        (self.bin / "nix").unlink()
        result = self.run_script("--duration", "1", "--delay", "0")
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("capture command unavailable: ffmpeg", result.stderr)
        self.assertIn("required command not found: nix", result.stderr)
        self.assertEqual(self.trace(), [])


if __name__ == "__main__":
    unittest.main()
