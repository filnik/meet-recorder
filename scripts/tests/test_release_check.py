"""Exercise the release skill's temporary tap with a fake Homebrew executable."""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


SKILL = Path(__file__).resolve().parents[2] / ".claude/skills/build-release/SKILL.md"


class TemporaryTapTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.tap = self.root / "Library/Taps/local/homebrew-release-check"
        self.tap.parent.parent.mkdir(parents=True)
        self.cask = self.root / "meet-recorder.rb"
        self.cask.write_text("fixture\n")
        self.log = self.root / "brew.log"
        brew = self.root / "brew"
        brew.write_text("""#!/bin/sh
if [ "$1" = --repository ]; then
    printf '%s\\n' "$BREW_FIXTURE"
    exit
fi
printf '%s\\n' "$1" >> "$BREW_TEST_LOG"
test -f "$XDG_CONFIG_HOME/../Casks/meet-recorder.rb" || exit 2
test "$1" != "$BREW_TEST_FAIL"
""")
        brew.chmod(0o700)
        blocks = re.findall(r"```(?:bash|sh)\n(.*?)\n```", SKILL.read_text(), re.DOTALL)
        self.block, = (block for block in blocks if "homebrew-release-check" in block)

    def check_release(self, fail):
        return subprocess.run(
            ["/bin/bash", "-c", 'cask=$1\n' + self.block, "check", str(self.cask)],
            env={"PATH": f"{self.root}:/usr/bin:/bin", "BREW_FIXTURE": str(self.root),
                 "BREW_TEST_LOG": str(self.log), "BREW_TEST_FAIL": fail},
            capture_output=True, text=True, timeout=5,
        )

    def test_each_failed_check_cleans_its_tap_and_allows_a_retry(self):
        for command in ("trust", "style", "audit", "livecheck"):
            with self.subTest(command=command):
                self.log.unlink(missing_ok=True)
                self.assertEqual(self.check_release(command).returncode, 1)
                expected = ["trust"] if command == "trust" else ["trust", "style", "audit", "livecheck"]
                self.assertEqual(self.log.read_text().splitlines(), expected)
                self.assertFalse(self.tap.parent.exists())
                self.assertEqual(self.check_release("").returncode, 0)
                self.assertFalse(self.tap.parent.exists())

    def test_a_preexisting_tap_is_left_intact(self):
        self.tap.mkdir(parents=True)
        marker = self.tap / "marker"
        marker.write_text("keep")
        self.assertEqual(self.check_release("").returncode, 1)
        self.assertEqual(marker.read_text(), "keep")
        self.assertFalse(self.log.exists())
