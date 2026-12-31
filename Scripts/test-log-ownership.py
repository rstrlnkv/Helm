#!/usr/bin/env python3
"""Exercise test.sh with a second writer while the first verdict is pending."""

import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest


class TestLogOwnership(unittest.TestCase):
    def test_explicit_log_is_exclusive_through_validation(self):
        self.check_contention("reading")

    def test_writer_keeps_log_after_runner_is_killed(self):
        self.check_contention("writing")

    def wait_for_file(self, path):
        deadline = time.monotonic() + 5
        while not path.exists():
            self.assertLess(time.monotonic(), deadline, str(path))
            time.sleep(0.01)

    def check_contention(self, phase):
        runner = ["/bin/bash", str(Path(__file__).resolve().with_name("test.sh"))]
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            log = root / "shared log"
            env = dict(os.environ, PATH=f"{root}:/usr/bin:/bin", TMPDIR=directory,
                       HELM_TEST_LOG=str(log), PHASE=phase)
            swift = root / "swift"
            swift.write_text("""#!/bin/bash
# Only the actual output descriptors should be needed to keep the lock.
exec 9>&-
touch "$MARKER.called"
echo "Test Case '-[Lab.LogTests $MARKER]' started."
if [[ $MARKER == first && $PHASE == writing ]]; then
    touch writing
    read -r -t 15 line
fi
echo "Test Case '-[Lab.LogTests $MARKER]' passed (0.001 seconds)." >&2
exec 1>&- 2>&-
touch "$MARKER.closed"
""")
            swift.chmod(0o700)
            # Pause the first read after Swift exits. Closing stdin releases it.
            grep = root / "grep"
            grep.write_text("""#!/bin/bash
if [[ $MARKER == first && $PHASE == reading && ! -e reading ]]; then
    touch reading
    read -r -t 15 line
fi
exec /usr/bin/grep "$@"
""")
            grep.chmod(0o700)
            with subprocess.Popen(runner, cwd=root, env=dict(env, MARKER="first"),
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  text=True) as owner:
                try:
                    self.wait_for_file(root / phase)
                    self.assertIsNone(owner.poll())
                    if phase == "writing":
                        owner.kill()
                        owner.wait(timeout=5)
                    original = log.read_text()
                    self.assertIn("LogTests first", original)
                    if phase == "writing":
                        self.assertNotIn("passed", original)
                    other = subprocess.run(runner, cwd=root, env=dict(env, MARKER="second"),
                                           capture_output=True, text=True, timeout=5)
                    self.assertEqual(log.read_text(), original, other.stdout)
                finally:
                    # EOF releases the paused child even if Bash is gone.
                    try:
                        verdict, _ = owner.communicate(timeout=5)
                    except subprocess.TimeoutExpired:
                        owner.kill()
                        raise
                    self.wait_for_file(root / "first.closed")

            if phase == "reading":
                self.assertEqual(owner.returncode, 0, verdict)
                self.assertIn("==> PASS", verdict)
            else:
                original += "Test Case '-[Lab.LogTests first]' passed (0.001 seconds).\n"
            self.assertEqual(log.read_text(), original, verdict + other.stdout)
            self.assertEqual(other.returncode, 1, other.stderr)
            self.assertIn("swift test exit=not run", other.stdout)
            self.assertFalse((root / "second.called").exists())
            subprocess.run(runner, cwd=root, env=dict(env, MARKER="reuse"),
                           check=True, capture_output=True, timeout=5)
            self.assertIn("LogTests reuse", log.read_text())
            self.assertNotIn("LogTests first", log.read_text())


if __name__ == "__main__":
    unittest.main()
