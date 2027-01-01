#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pyyaml"]
# ///
"""Write the email of a draft as a page, as a mail client shows it.

The body is what Buttondown makes of the draft: nothing is sent. The rest is
`email-frame.html`, with the title and the description of the draft.

Run it in the root of the repository. It needs what `site newsletters
--render` needs: the keys of the newsletters, and a build that is newer than
the draft.

usage: email-page.py DRAFT OUT_FILE
exit:  0 the page is written, 1 it is not, 2 the arguments are wrong
"""
from __future__ import annotations

import subprocess
import sys
from dataclasses import dataclass
from datetime import date
from html import escape
from pathlib import Path
from string import Template

import yaml

FRAME = Path(__file__).with_name("email-frame.html")


@dataclass(frozen=True)
class Head:
    """What the email says of a post above its body."""

    title: str
    description: str

    @staticmethod
    def of(draft: Path) -> Head | str:
        try:
            text = draft.read_text(encoding="utf-8")
        except OSError as problem:
            return f"{draft}: it cannot be read. {problem}"
        opening, mark, rest = text.partition("---\n")
        front, mark_of_end, _ = rest.partition("\n---")
        if opening.strip() or not mark or not mark_of_end:
            return f"{draft}: it has no front matter"
        try:
            stated = yaml.safe_load(front)
        except yaml.YAMLError as problem:
            return f"{draft}: its front matter is not YAML. {problem}"
        if not isinstance(stated, dict):
            return f"{draft}: its front matter is not a list of keys"
        missing = [key for key in ("title", "description") if not isinstance(stated.get(key), str)]
        if missing:
            return f"{draft}: its front matter has no text for {' and '.join(missing)}"
        return Head(stated["title"].strip(), stated["description"].strip())


def body_of(draft: Path) -> str | None:
    """The HTML that Buttondown makes of the draft. The command says why when there is none."""
    rendered = subprocess.run(
        ["stack", "exec", "site", "--", "newsletters", "--render", str(draft)],
        stdout=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        check=False,
    )
    return rendered.stdout if rendered.returncode == 0 else None


def main(draft: Path, out_file: Path) -> int:
    head = Head.of(draft)
    if isinstance(head, str):
        print(head, file=sys.stderr)
        return 1
    body = body_of(draft)
    if body is None:
        return 1
    today = date.today()
    page = Template(FRAME.read_text(encoding="utf-8")).substitute(
        title=escape(head.title),
        description=escape(head.description),
        date=f"{today:%B} {today.day}, {today.year}",
        body=body,
    )
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text(page, encoding="utf-8")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    sys.exit(main(Path(sys.argv[1]), Path(sys.argv[2])))
