"""Run behavior checks unless the complete diff is known to be documentation-only."""

import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def needs_tests(base, head, root=ROOT):
    if not re.fullmatch(r"[a-fA-F0-9]{40}", base) or base == "0" * 40:
        return True
    result = subprocess.run(
        ["git", "diff", "--no-renames", "--name-only", "-z", base, head, "--"],
        cwd=root,
        capture_output=True,
        check=False,
    )
    if result.returncode or not result.stdout:
        return True
    return any(
        name != b"LICENSE" and not name.endswith(b".md")
        for name in result.stdout.rstrip(b"\0").split(b"\0")
    )


if __name__ == "__main__":
    run_tests = str(needs_tests(os.environ.get("BASE_SHA", ""), "HEAD")).lower()
    print(f"Behavior tests required: {run_tests}")
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            print(f"tests={run_tests}", file=output)
