#!/usr/bin/env python3
"""Turn an LCOV file into a Markdown line-coverage table.

Usage: lcov_summary.py <lcov.info> <title> [--strip PREFIX]

Prints per-file and total line coverage (LF/LH records) so a CI job can append
it to $GITHUB_STEP_SUMMARY. Reports what the tests measured; it sets no gate.
"""

import sys
from pathlib import Path


def parse(path):
    files, current = [], None
    for raw in Path(path).read_text().splitlines():
        line = raw.strip()
        if line.startswith("SF:"):
            current = {"file": line[3:], "found": 0, "hit": 0}
        elif current is not None and line.startswith("LF:"):
            current["found"] = int(line[3:])
        elif current is not None and line.startswith("LH:"):
            current["hit"] = int(line[3:])
        elif line == "end_of_record" and current is not None:
            files.append(current)
            current = None
    return files


def pct(hit, found):
    return 100.0 if found == 0 else 100.0 * hit / found


def render(files, title, strip=""):
    found = sum(f["found"] for f in files)
    hit = sum(f["hit"] for f in files)
    out = [f"### {title}: {pct(hit, found):.1f}% of lines ({hit}/{found})", "", "| File | Lines | Covered |", "|---|---:|---:|"]
    for f in sorted(files, key=lambda f: f["file"]):
        name = f["file"]
        if strip and strip in name:
            name = name.split(strip, 1)[1]
        out.append(f"| `{name}` | {f['hit']}/{f['found']} | {pct(f['hit'], f['found']):.1f}% |")
    return "\n".join(out) + "\n"


def main(argv):
    if len(argv) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    strip = ""
    if "--strip" in argv:
        i = argv.index("--strip")
        strip = argv[i + 1]
        argv = argv[:i] + argv[i + 2 :]
    files = parse(argv[1])
    if not files:
        print(f"no coverage records in {argv[1]}", file=sys.stderr)
        return 1
    sys.stdout.write(render(files, argv[2], strip))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
