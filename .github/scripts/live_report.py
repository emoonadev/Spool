#!/usr/bin/env python3
"""Turns the live checks' reports into one GitHub issue.

    live_report.py REPORT_DIR [--dry-run]

One issue (label `live-checks`) is open while something is broken: opened at the first failure,
commented only when the list of failures changes, closed when everything is back. A new `broken`
check also starts the Claude workflow, which looks for a fix. A check that
could not conclude (`unknown`) neither opens the issue nor counts as repaired. So does a run whose job
GitHub never started (no runner available).
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

PLATFORMS = ("iOS", "macOS")
LABEL = "live-checks"
TITLE = "Live checks: YouTube changed something the app relies on"
STATE = re.compile(r"<!-- live-checks (\[.*?\]) -->")
ALERTS = ("broken", "reconnect")


def unstarted(jobs):
    """The platforms whose job ran no step at all: GitHub never gave it a runner."""
    names = {job["name"] for job in jobs if not job["steps"]}
    return {platform for platform in PLATFORMS if f"Live ({platform})" in names}


def load(directory, never_started=()):
    """`{"iOS: check id": {"status", "detail"}}`, with an entry for a run that proved nothing."""
    checks = {}
    for platform in PLATFORMS:
        run = f"{platform}: run"
        path = Path(directory) / f"{platform}.json"
        try:
            report = json.loads(path.read_text())
        except (OSError, ValueError):
            if platform in never_started:
                checks[run] = {"status": "unknown", "detail": "the job never started: no runner"}
            else:
                checks[run] = {"status": "broken", "detail": "no report: the build or the checks crashed"}
            continue
        results = report["results"]
        for result in results:
            checks[f"{platform}: {result['id']}"] = {"status": result["status"], "detail": result["detail"]}
        unknown = sum(r["status"] == "unknown" for r in results)
        if not report["finished"]:
            checks[run] = {"status": "broken", "detail": f"stopped after {len(results)} checks"}
        elif not results or unknown * 2 > len(results):
            checks[run] = {"status": "broken", "detail": f"inconclusive: {unknown} of {len(results)} checks could not run"}
        else:
            checks[run] = {"status": "ok", "detail": f"{len(results)} checks"}
    return checks


def failures(checks, previous):
    """What is failing now: today's failures, plus earlier ones today's run says nothing about."""
    now = {name for name, check in checks.items() if check["status"] in ALERTS}
    for name in previous:
        platform = name.split(":")[0]
        status = checks.get(name, {}).get("status")
        stopped = checks.get(f"{platform}: run", {}).get("status") != "ok"
        if status == "unknown" or (status is None and stopped):
            now.add(name)
    return sorted(now)


def clean(text):
    """Page text in a table cell: no Markdown, mentions or markup."""
    return re.sub(r"[`|<>@\r\n]", " ", text)[:400].strip()


def table(names, checks):
    rows = ["| Check | Status | Detail |", "|---|---|---|"]
    for name in names:
        check = checks.get(name, {"status": "unknown", "detail": "not run"})
        rows.append(f"| {clean(name)} | {check['status']} | `{clean(check['detail']) or '-'}` |")
    return "\n".join(rows)


def body(failing, checks, run_url):
    parts = [
        "The daily live checks run the app's clients, parsers and players against YouTube. These fail:",
        table(failing, checks),
    ]
    if any(checks.get(name, {}).get("status") == "reconnect" for name in failing):
        parts.append("**Reconnect:** the test account's session is over. Run `.github/scripts/live-login.sh` on a Mac.")
    parts.append(f"[Last run]({run_url}). This issue updates itself and closes when everything works again.")
    parts.append(f"<!-- live-checks {json.dumps(failing)} -->")
    return "\n\n".join(parts)


def plan(checks, issue, run_url):
    """The change to make: `(action, body, comment)`, with `issue` the open one or `None`."""
    match = STATE.search(issue["body"] or "") if issue else None
    previous = json.loads(match.group(1)) if match else []
    failing = failures(checks, previous)
    if not failing:
        return ("close", None, f"Everything works again ([run]({run_url})).") if issue else ("none", None, None)
    text = body(failing, checks, run_url)
    if not issue:
        return "open", text, None
    added = sorted(set(failing) - set(previous))
    fixed = sorted(set(previous) - set(failing))
    lines = []
    if added:
        lines.append("**New failures**\n\n" + table(added, checks))
    if fixed:
        lines.append("**Working again:** " + ", ".join(clean(name) for name in fixed))
    return "update", text, "\n\n".join(lines) or None


def needs_fix(checks, issue):
    """Whether something newly broke in the code. An expired session needs a sign-in, not a fix."""
    match = STATE.search(issue["body"] or "") if issue else None
    previous = json.loads(match.group(1)) if match else []
    new = set(failures(checks, previous)) - set(previous)
    return any(checks.get(name, {}).get("status") == "broken" for name in new)


def gh(*arguments, stdin=None):
    return subprocess.run(["gh", *arguments], input=stdin, text=True, check=True, capture_output=True).stdout


def run_jobs():
    """This workflow run's jobs, or none when GitHub cannot say: a missing report then stays `broken`."""
    run_id = os.environ.get("GITHUB_RUN_ID")
    if not run_id:
        return []
    try:
        return json.loads(gh("api", f"repos/{{owner}}/{{repo}}/actions/runs/{run_id}/jobs"))["jobs"]
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError):
        return []


def main():
    directory = sys.argv[1]
    dry_run = "--dry-run" in sys.argv
    run_url = os.environ.get("RUN_URL", "https://github.com")
    checks = load(directory, unstarted(run_jobs()))

    shown = sorted(name for name, check in checks.items() if check["status"] != "ok")
    ok = len(checks) - len(shown)
    summary = f"## Live checks: {ok} of {len(checks)} ok\n\n" + (table(shown, checks) if shown else "") + "\n"
    print(summary)
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a") as file:
            file.write(summary)

    issue = None
    if not dry_run:
        # Only the workflow's own issue: anyone can open one on a public repository.
        found = json.loads(gh("issue", "list", "--label", LABEL, "--state", "open", "--app", "github-actions",
                              "--json", "number,body", "--limit", "1"))
        issue = found[0] if found else None
    action, text, comment = plan(checks, issue, run_url)
    print(f"Issue: {action}")
    if dry_run:
        return
    if action == "open":
        gh("label", "create", LABEL, "--color", "d73a4a", "--description", "Daily checks against YouTube", "--force")
        url = gh("issue", "create", "--title", TITLE, "--label", LABEL, "--assignee", os.environ["OWNER"],
                 "--body-file", "-", stdin=text)
        number = url.strip().rsplit("/", 1)[-1]
    elif action == "update":
        gh("issue", "edit", str(issue["number"]), "--body-file", "-", stdin=text)
    if comment:
        gh("issue", "comment", str(issue["number"]), "--body-file", "-", stdin=comment)
    if action == "close":
        gh("issue", "close", str(issue["number"]))
    if needs_fix(checks, issue):
        # Events made with the workflow's token start nothing, except a dispatch.
        gh("workflow", "run", "claude.yml", "-f", f"issue={issue['number'] if issue else number}")


if __name__ == "__main__":
    main()
