"""Synthetic backup receipts, including the distinction between point and check times."""
import json
from pathlib import Path
import tempfile
import unittest

from fleetlight import jobs, mobile_feed, probe


class BackupTests(unittest.TestCase):
    now = 1796100000

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.config = self.home / ".config/fleetlight/backup-checks.json"
        self.config.parent.mkdir(parents=True)
        self.status = self.home / ".local/share/example/status"
        self.status.mkdir(parents=True)
        self.config.write_text(json.dumps({
            "cloud": {"name": "Provider", "kind": "provider", "file": "example/status/cloud.json", "maxAgeHours": 28},
            "disk": {"name": "Local disk", "kind": "copy", "file": "example/status/disk.json"},
        }))
        self.failed = {"id": "cloud", "scope": "launchd", "own": True, "scheduled": True,
                       "state": "failed", "last": self.now, "schedule": {"every": 1800}}
        self.good = dict(self.failed, id="disk", state="ok")

    def test_receipts_are_independent_and_do_not_change_alerts(self):
        now = self.now
        (self.status / "cloud.json").write_text(json.dumps(dict(
            ok=False, latest=now-200000, verified=now-190000, checked=now, detail="private reason")))
        (self.status / "disk.json").write_text(json.dumps(dict(ok=True, latest=now-600, checked=now)))
        found = probe.with_backup_checks([self.good, self.failed], self.home, now)
        self.assertIn("Last verified", " ".join(jobs.backup_text(found[0])))
        self.assertIn("Restore point", " ".join(jobs.backup_text(found[1])))
        rows = mobile_feed.scheduled_jobs({"scheduled_jobs": found}, now)
        self.assertTrue(rows[0]["alerting"])
        self.assertEqual(rows[0]["backup"], dict(kind="provider", status="overdue", backupAt=mobile_feed.iso(now-200000),
                                                checkedAt=mobile_feed.iso(now), verifiedAt=mobile_feed.iso(now-190000)))
        self.assertEqual(rows[1]["backup"]["status"], "verified")
        self.assertEqual(rows[1]["backup"]["verifiedAt"], mobile_feed.iso(now))
        self.assertNotIn("private", json.dumps(rows))
        self.assertNotIn("cloud.json", json.dumps(found))
        self.assertFalse(mobile_feed.scheduled_jobs({"scheduled_jobs": found, "quiet_jobs": ["cloud"]}, now)[0]["alerting"])

    def test_no_false_success_from_stale_pending_future_or_failed_check(self):
        now = self.now
        for receipt, expected in [
            ({}, "unknown"), ({"ok": True, "checked": now}, "unknown"),
            (dict(ok=True, latest=now+1000, checked=now), "unknown"),
            (dict(ok=True, latest=now-9000, checked=now-7000), "stale"),
            (dict(ok=False, latest=now-600, checked=now), "failed"),
            (dict(ok=True, latest=True, checked=now), "unknown"),
        ]:
            result = probe.backup_receipt(receipt, self.good, now, None)
            self.assertEqual(result["status"], expected)
        self.assertNotIn("verified", result)
        self.assertEqual(probe.backup_receipt(dict(ok=True, latest=now, checked=now), self.failed, now, None)["status"], "failed")

    def test_malformed_receipt_symlink_and_unconfigured_job(self):
        path = self.status / "disk.json"
        for data in (b"{}", b"[]", b"[", b"x"*9000, b"\xff"):
            path.write_bytes(data)
            self.assertEqual(probe.with_backup_checks([self.good.copy()], self.home, self.now)[0]["backup"]["status"], "unknown")
        path.unlink()
        path.symlink_to(self.config)
        self.assertEqual(probe.backup_json(path, 8192), {})
        self.config.write_text("{")
        self.assertEqual(probe.with_backup_checks([self.good.copy()], self.home, self.now), [self.good])

    def test_backup_not_displaced_by_ordinary_jobs(self):
        rows = [dict(self.good, id="job"+str(i)) for i in range(30)]
        rows.append(dict(self.good, name="Z", backup=dict(kind="copy", status="unknown")))
        result = mobile_feed.scheduled_jobs({"scheduled_jobs": rows}, self.now)
        self.assertEqual(len(result), 24)
        self.assertEqual(result[0]["id"], "disk")
