"""Join the hard-wrapped lines of Markdown paragraphs; stdin to stdout.

For pull request descriptions made from commit messages: GitHub renders
every newline there as a line break, so text wrapped at 72 columns arrives
ragged. Only newlines are removed, never a character rewritten, and a line
is joined to the one before only when both are plainly prose (or the one
before is a list item it continues). Everything else passes through as it
came: fenced and indented code, headings, quotes, tables, rules, trailers,
and lines that end in a deliberate break.
"""

import re
import sys

FENCE = re.compile(r" {0,3}(```|~~~)")
ITEM = re.compile(r"\s*([-*+]|\d+[.)])\s")
# Starts a block of its own: heading, quote, table row, or a rule / setext
# underline.
ALONE = re.compile(r"\s*([#>|]|([-=*_]\s*){3,}$)")
# `Co-Authored-By: …`, `Signed-off-by: …`. Also matches prose that happens
# to start `Word: `, which then merely keeps its line break.
TRAILER = re.compile(r"[A-Za-z][A-Za-z0-9-]*: \S")


def unwrap(lines):
    out = []
    # Whether the last line of `out` may take a continuation, and whether
    # it belongs to a list item (where an indented line continues the item
    # instead of being code).
    open_ = in_item = False
    fence = None
    for line in lines:
        mark = FENCE.match(line)
        if fence:
            out.append(line)
            if mark and mark.group(1) == fence and line.strip() == fence:
                fence = None
            continue
        if mark:
            fence = mark.group(1)
            out.append(line)
            open_ = in_item = False
            continue

        hard_break = line.endswith("  ") or line.endswith("\\")
        if not line.strip() or ALONE.match(line) or TRAILER.match(line):
            out.append(line)
            open_ = in_item = False
        elif ITEM.match(line):
            out.append(line)
            open_, in_item = not hard_break, True
        elif line.startswith("    ") and not (open_ and in_item):
            out.append(line)  # indented code
            open_ = in_item = False
        elif open_:
            out[-1] = out[-1].rstrip() + " " + line.strip()
            open_ = not hard_break
        else:
            out.append(line)
            open_, in_item = not hard_break, False
    return out


if __name__ == "__main__":
    text = sys.stdin.read().splitlines()
    sys.stdout.write("".join(line + "\n" for line in unwrap(text)))
