"""Exercise the change plan with real Git diffs in a temporary repository."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from change_plan import needs_tests


class ChangePlanTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.git("init", "--quiet")
        self.base = self.commit("README.md", "Example documentation\n")

    def git(self, *args):
        return subprocess.check_output(
            ["git", "-c", "user.name=Test", "-c", "user.email=test@example.com",
             "-c", "commit.gpgsign=false", "-c", "core.hooksPath=" + os.devnull, *args],
            cwd=self.root,
            text=True,
        ).strip()

    def commit(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")
        self.git("add", "--", path)
        self.git("commit", "--quiet", "-m", path)
        return self.git("rev-parse", "HEAD")

    def test_docs_only_skip(self):
        head = self.commit("README.md", "Updated documentation\n")
        self.assertFalse(needs_tests(self.base, head, self.root))

    def test_behavior_inputs_require_tests(self):
        for path in ("compose.yml", "compose.local.yml.example", "data/nginx/example.conf", ".github/workflows/ci.yml", "unknown"):
            with self.subTest(path=path):
                base = self.git("rev-parse", "HEAD")
                head = self.commit(path, "Changed\n")
                self.assertTrue(needs_tests(base, head, self.root))

    def test_unknown_and_empty_diffs_require_tests(self):
        for base in ("", "0" * 40, "a" * 40, self.base):
            with self.subTest(base=base):
                self.assertTrue(needs_tests(base, self.base, self.root))


if __name__ == "__main__":
    unittest.main()
