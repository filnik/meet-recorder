#!/usr/bin/env python3
# Tests of verify_quotes.py on Italian quotes with accents.
# Run from the repository root: python3 -m unittest discover -s skill/call-notes/tests -v
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

VERIFY = Path(__file__).resolve().parent.parent / "scripts" / "verify_quotes.py"

SRT = """1
00:00:05,000 --> 00:00:09,000
Perché è così che l'abbiamo deciso, giovedì.

2
00:00:12,000 --> 00:00:15,000
Va bene, cosa facciamo con la release?
"""


def run(minute):
    with tempfile.TemporaryDirectory() as tmp:
        md, srt = Path(tmp) / "minute.md", Path(tmp) / "transcript.srt"
        md.write_text(minute, encoding="utf-8")
        srt.write_text(SRT, encoding="utf-8")
        done = subprocess.run([sys.executable, str(VERIFY), "--strict", str(md), str(srt)],
                              capture_output=True, text=True)
        return done.returncode, done.stdout.replace(str(md), "minute.md")


class VerifyQuotes(unittest.TestCase):
    def test_an_accurate_quote_with_accents_passes(self):
        code, out = run('`[00:05]` *"Perché è così che l\'abbiamo deciso"*\n')
        self.assertEqual(code, 0, out)
        self.assertEqual(out.splitlines(), ["minute.md: ok 1, screen 0, without anchor 0", "failed 0"])

    def test_a_quote_that_changes_an_accented_word_fails(self):
        code, out = run('`[00:05]` *"Perché è cosa che l\'abbiamo deciso"*\n')
        self.assertEqual(code, 1)
        self.assertTrue(out.splitlines()[0].startswith("MISSING  minute.md:1"), out)
        self.assertEqual(out.splitlines()[-1], "failed 1")

    def test_a_misquote_that_only_differs_in_an_accented_letter_fails(self):
        code, out = run('`[00:12]` *"Va bene, così"*\n')
        self.assertEqual(code, 1, out)
        self.assertIn("MISSING", out)

    def test_a_word_cut_short_does_not_match_inside_a_longer_one(self):
        code, out = run('`[00:12]` *"bene, cos"*\n')
        self.assertEqual(code, 1, out)
        self.assertIn("MISSING", out)

    def test_accents_written_or_dropped_read_the_same(self):
        code, out = run('`[00:05]` *"perche e cosi"*\n')
        self.assertEqual(code, 0, out)


if __name__ == "__main__":
    unittest.main()
