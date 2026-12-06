#!/usr/bin/env python3
"""Claude Code PostToolUse hook for Edit/Write on Sources/**/*.swift.

1. Regenerates docs/catalog (about a second, no tokens).
2. Runs jscpd and reports clones that overlap the lines just written, so the agent reuses or
   extracts code instead of copying it. Exit code 2 hands the report back to the agent.
Pre-existing clones elsewhere in the file are not reported.
"""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

JSCPD = ["npx", "-y", "jscpd@5.4.3"]


def edited_lines(path: Path, tool_input: dict) -> tuple[int, int]:
    text = path.read_text(encoding="utf-8")
    snippets = [e.get("new_string", "") for e in tool_input.get("edits", [])] or [tool_input.get("new_string")]
    ranges = []
    for snippet in snippets:
        if not snippet:
            continue
        pos = text.find(snippet)
        if pos >= 0:
            start = text.count("\n", 0, pos) + 1
            ranges.append((start, start + snippet.count("\n")))
    if not ranges:  # Write, or the snippet moved: the whole file
        return 1, text.count("\n") + 1
    return min(r[0] for r in ranges), max(r[1] for r in ranges)


def main() -> int:
    event = json.load(sys.stdin)
    tool_input = event.get("tool_input", {})
    root = Path(os.environ.get("CLAUDE_PROJECT_DIR") or event.get("cwd") or ".").resolve()
    path = Path(tool_input.get("file_path", "")).resolve()
    sources = root / "Sources"
    if path.suffix != ".swift" or sources not in path.parents or not path.exists():
        return 0

    subprocess.run([sys.executable, str(root / ".github/scripts/catalog.py")], cwd=root,
                   capture_output=True, timeout=60)

    first, last = edited_lines(path, tool_input)
    with tempfile.TemporaryDirectory() as out:
        try:
            subprocess.run(JSCPD + ["--config", str(root / ".jscpd.json"), "--absolute",
                                    "--threshold", "100", "--reporters", "json", "--output", out,
                                    "--silent", str(sources)],
                           cwd=root, capture_output=True, timeout=120)
            report = json.loads((Path(out) / "jscpd-report.json").read_text())
        except (OSError, subprocess.TimeoutExpired, ValueError):
            return 0  # no node/npx or no report: never block the edit on tooling

    hits = []
    for d in report.get("duplicates", []):
        for mine, other in ((d["firstFile"], d["secondFile"]), (d["secondFile"], d["firstFile"])):
            if Path(mine["name"]).resolve() == path and mine["start"] <= last and mine["end"] >= first:
                rel = Path(other["name"]).resolve().relative_to(root)
                hits.append(f"- lines {mine['start']}-{mine['end']} duplicate {rel}:{other['start']}-{other['end']} "
                            f"({d['lines']} lines)")
                break
    if not hits:
        return 0
    print("Duplicate code detected in what you just wrote "
          f"({path.relative_to(root)}):\n" + "\n".join(hits[:10]) +
          "\nReuse the existing code, or extract the shared part into one helper used by both places "
          "(see docs/catalog). Keep the copy only if the two must evolve separately, and say why.",
          file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
