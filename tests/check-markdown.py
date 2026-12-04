"""Check repository-local links and images without contacting external sites."""

import re
import subprocess
from collections import Counter
from pathlib import Path
from urllib.parse import unquote, urlsplit

from markdown_it import MarkdownIt

ROOT = Path(__file__).resolve().parents[1]
MARKDOWN = MarkdownIt()


def anchors(path):
    counts = Counter()
    headings = set()
    tokens = MARKDOWN.parse(path.read_text(encoding="utf-8"))
    for index, token in enumerate(tokens):
        if token.type == "heading_open":
            children = tokens[index + 1].children or []
            title = "".join(child.content for child in children if child.type in {"text", "code_inline"})
            slug = re.sub(r"[^\w -]", "", title.lower()).replace(" ", "-")
            suffix = counts[slug]
            headings.add(f"{slug}-{suffix}" if suffix else slug)
            counts[slug] += 1
    return headings


def main():
    filenames = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "*.md"],
        cwd=ROOT,
    ).decode().split("\0")
    failed = False
    for name in filter(None, filenames):
        path = ROOT / name
        if not path.is_file():
            continue
        for token in MARKDOWN.parse(path.read_text(encoding="utf-8")):
            for child in token.children or []:
                if child.type not in {"link_open", "image"}:
                    continue
                href = child.attrGet("href" if child.type == "link_open" else "src")
                parts = urlsplit(href)
                if parts.scheme or parts.netloc:
                    continue
                relative = unquote(parts.path)
                if relative.startswith("/"):
                    target = (ROOT / relative.lstrip("/")).resolve()
                else:
                    target = (path.parent / relative).resolve() if relative else path
                if not target.is_relative_to(ROOT) or not target.exists():
                    print(f"{name}:{token.map[0] + 1}: invalid local link {href}")
                    failed = True
                elif parts.fragment and target.is_file() and target.suffix == ".md":
                    if unquote(parts.fragment) not in anchors(target):
                        print(f"{name}:{token.map[0] + 1}: missing Markdown heading {href}")
                        failed = True
    return failed


if __name__ == "__main__":
    raise SystemExit(main())
