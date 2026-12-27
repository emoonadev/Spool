import json
import tempfile
import unittest
from pathlib import Path

import live_report as live


def report(platform, finished=True, **statuses):
    results = [{"id": i, "status": s, "detail": "d"} for i, s in statuses.items()]
    return {"platform": platform, "finished": finished, "results": results}


def load(*reports, never_started=()):
    with tempfile.TemporaryDirectory() as directory:
        for item in reports:
            (Path(directory) / f"{item['platform']}.json").write_text(json.dumps(item))
        return live.load(directory, never_started)


def issue(*failing):
    return {"number": 1, "body": live.body(list(failing), {}, "url")}


class LiveReportTests(unittest.TestCase):
    good = report("macOS", a="ok", b="ok", c="ok")

    def test_all_ok_does_nothing(self):
        self.assertEqual(live.plan(load(report("iOS", a="ok"), self.good), None, "url")[0], "none")

    def test_failure_opens_an_issue(self):
        action, text, _ = live.plan(load(report("iOS", a="broken", b="ok"), self.good), None, "url")
        self.assertEqual(action, "open")
        self.assertIn("iOS: a", text)
        self.assertNotIn("iOS: b", text)

    def test_unknown_alone_does_not_alert(self):
        checks = load(report("iOS", a="unknown", b="ok", c="ok"), self.good)
        self.assertEqual(live.plan(checks, None, "url")[0], "none")

    def test_mostly_unknown_alerts(self):
        checks = load(report("iOS", a="unknown", b="unknown", c="ok"), self.good)
        self.assertEqual(live.failures(checks, []), ["iOS: run"])

    def test_missing_and_unfinished_reports_alert(self):
        checks = load(report("iOS", finished=False, a="ok"))
        self.assertEqual(live.failures(checks, []), ["iOS: run", "macOS: run"])

    def test_job_without_a_runner_does_not_alert(self):
        jobs = [{"name": "Live (iOS)", "steps": []}, {"name": "Live (macOS)", "steps": [{"name": "Build"}]}]
        self.assertEqual(live.unstarted(jobs), {"iOS"})
        checks = load(self.good, never_started=live.unstarted(jobs))
        self.assertEqual(live.plan(checks, None, "url")[0], "none")
        self.assertFalse(live.needs_fix(checks, None))
        self.assertIn("iOS: a", live.failures(checks, ["iOS: a"]))

    def test_same_failure_updates_without_a_comment(self):
        checks = load(report("iOS", a="broken", b="ok"), self.good)
        action, _, comment = live.plan(checks, issue("iOS: a"), "url")
        self.assertEqual((action, comment), ("update", None))

    def test_changes_are_commented(self):
        checks = load(report("iOS", a="ok", b="broken"), self.good)
        _, _, comment = live.plan(checks, issue("iOS: a"), "url")
        self.assertIn("New failures", comment)
        self.assertIn("Working again:** iOS: a", comment)

    def test_unknown_is_not_a_repair(self):
        checks = load(report("iOS", a="unknown", b="ok", c="ok"), self.good)
        self.assertEqual(live.plan(checks, issue("iOS: a"), "url")[0], "update")

    def test_not_run_is_not_a_repair_when_the_run_stopped(self):
        checks = load(self.good)
        self.assertIn("iOS: a", live.failures(checks, ["iOS: a"]))

    def test_removed_check_is_dropped(self):
        checks = load(report("iOS", b="ok"), self.good)
        self.assertEqual(live.plan(checks, issue("iOS: a"), "url")[0], "close")

    def test_reconnect_says_what_to_do(self):
        checks = load(report("iOS", a="reconnect", b="ok"), self.good)
        self.assertIn("live-login.sh", live.plan(checks, None, "url")[1])

    def test_only_new_broken_checks_need_a_fix(self):
        broken = load(report("iOS", a="broken", b="ok"), self.good)
        self.assertTrue(live.needs_fix(broken, None))
        self.assertFalse(live.needs_fix(broken, issue("iOS: a")))
        expired = load(report("iOS", a="reconnect", b="ok"), self.good)
        self.assertFalse(live.needs_fix(expired, None))

    def test_page_text_cannot_inject_markdown(self):
        self.assertEqual(live.clean("a`b|c\n@d <!--"), "a b c  d  !--")


if __name__ == "__main__":
    unittest.main()
