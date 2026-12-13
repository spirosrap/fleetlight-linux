import json
import plistlib
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

from fleetlight import config, jobs, mobile_feed, probe
from fleetlight.monitor import issues

STARTED, SUCCEEDED, FAILED, FINISHED, START_FAILED = (probe.JOB_STARTED, probe.JOB_SUCCEEDED, probe.JOB_FAILED,
                                                     probe.JOB_FINISHED, probe.JOB_START_FAILED)


def entry(at, kind, unit="backup.service", user=False, **fields):
    return {"at": at, "MESSAGE_ID": kind, ("USER_UNIT" if user else "UNIT"): unit, **fields}


class ProbeParsingTests(unittest.TestCase):
    def test_timestamps(self):
        self.assertEqual(probe.unit_time("@1796521421"), 1796521421.0)
        self.assertEqual(probe.unit_time(1796521421000000), 1796521421.0)
        self.assertIsNone(probe.unit_time(""))
        self.assertIsNone(probe.unit_time(0))
        self.assertIsNone(probe.unit_time("n/a"))
        local = time.mktime((2026, 12, 6, 20, 34, 12, 0, 0, -1))
        self.assertEqual(probe.unit_time("Sun 2026-12-06 20:34:12 EET"), local)

    def test_show_output_by_unit_keeps_every_timer_line(self):
        raw = ("Id=a.timer\nTimersMonotonic={ OnUnitActiveUSec=2min ; next_elapse=1min }\n"
               "TimersMonotonic={ OnStartupUSec=1min ; next_elapse=0 }\n\nId=a.service\nResult=success\nDescription=A\n")
        blocks = probe.unit_blocks(raw)
        self.assertEqual(set(blocks), {"a.timer", "a.service"})
        self.assertEqual(len(blocks["a.timer"]["TimersMonotonic"]), 2)
        self.assertEqual(probe.timer_schedule(blocks["a.timer"]), {"calendar": [], "every": 120, "after_start": False})
        calendar = {"TimersCalendar": ["{ OnCalendar=*-*-* 03:30:00 ; next_elapse=@1796607000 }"]}
        self.assertEqual(probe.timer_schedule(calendar)["calendar"], ["*-*-* 03:30:00"])
        self.assertTrue(probe.timer_schedule({"TimersMonotonic": ["{ OnBootUSec=15min ; next_elapse=0 }"]})["after_start"])
        self.assertEqual(probe.timespan("1h 30min"), 5400)
        period = probe.timer_period
        self.assertEqual(period({"calendar": ["*-*-* 03:30:00"]}, 1000, 990), 0)
        self.assertEqual(period({"calendar": ["*-*-* 00,12:00:00"]}), 43200)
        self.assertEqual(period({"calendar": ["*-*-* *:00:00", "Sun *-*-* 04:30:00"]}), 3600)
        self.assertEqual(period({"calendar": ["*-*-* 07..23:30:00 Europe/Athens"]}), 3600)
        self.assertEqual(period({"calendar": ["*-*-* *:00/5:00"]}), 600)
        self.assertEqual(period({"calendar": [], "every": 120}), 120)
        self.assertEqual(period({"calendar": []}, 1300, 1000), 300)
        self.assertIsNone(probe.timespan("soon"))

    def test_runs_from_the_journal_count_each_run_once(self):
        # The system manager reports a run's end twice; the user's manager reports "Finished" only.
        entries = [entry(100, STARTED), entry(160, SUCCEEDED), entry(160.001, FINISHED, JOB_RESULT="done"),
                   entry(200, STARTED), entry(202, FAILED, UNIT_RESULT="exit-code"), entry(202.001, START_FAILED, JOB_RESULT="failed"),
                   entry(300, STARTED, "sync.service", True), entry(305, FINISHED, "sync.service", True, JOB_RESULT="done"),
                   entry(400, STARTED, "other.service")]
        with patch.object(probe, "journal_entries", return_value=entries):
            system = probe.job_runs(["backup.service", "other.service"], False, 0)
        self.assertEqual(system["backup.service"], [{"start": 100, "end": 160, "ok": True, "result": None},
                                                   {"start": 200, "end": 202, "ok": False, "result": "exit-code"}])
        self.assertNotIn("other.service", system)
        with patch.object(probe, "journal_entries", return_value=entries):
            user = probe.job_runs(["sync.service"], True, 0)
        self.assertEqual(user["sync.service"], [{"start": 300, "end": 305, "ok": True, "result": None}])

    def test_without_n_when_reading_a_window(self):
        with patch.object(probe, "command", return_value="") as run:
            probe.job_runs(["a.service"], False, 1000)
        arguments = run.call_args[0][0]
        self.assertIn("--since=@1000", arguments)
        self.assertNotIn("-n", arguments)

    def test_failures_in_a_row_until_the_last_good_run(self):
        newest_first = [entry(900, START_FAILED), entry(899.9, FAILED), entry(800, START_FAILED), entry(799.9, FAILED),
                        entry(700, FINISHED, JOB_RESULT="done"), entry(600, FAILED)]
        with patch.object(probe, "journal_entries", return_value=newest_first):
            self.assertEqual(probe.failure_streak("backup.service", False),
                             {"streak": 2, "last_success": 700, "failing_since": 800})
        with patch.object(probe, "journal_entries", return_value=newest_first[:4]):
            found = probe.failure_streak("backup.service", False)
        self.assertEqual((found["streak"], found["last_success"], found["streak_capped"]), (2, None, False))
        with patch.object(probe, "journal_entries", return_value=[]):
            self.assertEqual(probe.failure_streak("backup.service", False), {})

    def test_the_line_that_says_why(self):
        traceback = ["Traceback (most recent call last):", '  File "x.py", line 3, in <module>', "    main()",
                     "feed.SourceUnavailable: the shop changed its page"]
        self.assertEqual(probe.failure_reason(traceback), "feed.SourceUnavailable: the shop changed its page")
        nested = ['{"status": "failed", "sources": {"shop": {"error": "ambiguous prices"}}}', '{"phase": "success"}']
        self.assertEqual(probe.failure_reason(nested), "ambiguous prices")
        lines = ['{"level": 2, "message": "fopen(/data/x): Permission denied"}', "Your data directory is invalid.",
                 "An unhandled exception has been thrown:"]
        self.assertEqual(probe.failure_reason(lines), "Your data directory is invalid.")
        self.assertEqual(probe.failure_reason(["Starting", "all done"]), "all done")
        self.assertIsNone(probe.failure_reason([]))

    def test_systemd_jobs_end_to_end(self):
        now = 1_800_000_000
        timers = [{"unit": "backup.timer", "activates": "backup.service", "next": (now + 3600) * 10**6, "last": (now - 600) * 10**6},
                  {"unit": "man-db.timer", "activates": "man-db.service", "next": (now + 7200) * 10**6, "last": (now - 900) * 10**6},
                  {"unit": "scan.timer", "activates": "scan.service", "next": 0, "last": (now - 120) * 10**6}]
        show = "\n".join([
            "Id=backup.timer", "FragmentPath=/etc/systemd/system/backup.timer", "ActiveState=active",
            "TimersCalendar={ OnCalendar=*-*-* 03:30:00 ; next_elapse=@%d }" % (now + 3600), "",
            "Id=man-db.timer", "FragmentPath=/usr/lib/systemd/system/man-db.timer", "ActiveState=active",
            "TimersCalendar={ OnCalendar=*-*-* 00:00:00 ; next_elapse=@%d }" % (now + 7200), "",
            "Id=scan.timer", "FragmentPath=/etc/systemd/system/scan.timer", "ActiveState=active",
            "TimersMonotonic={ OnUnitActiveUSec=1h ; next_elapse=1h }", "",
            "Id=backup.service", "Description=Nightly backup", "ActiveState=failed", "SubState=failed", "Result=exit-code",
            "ExecMainCode=1", "ExecMainStatus=1", "ExecMainStartTimestamp=@%d" % (now - 600),
            "ExecMainExitTimestamp=@%d" % (now - 598), "", "Id=man-db.service", "Description=Daily man-db regeneration",
            "ActiveState=inactive", "Result=success", "ExecMainStartTimestamp=@%d" % (now - 900),
            "ExecMainExitTimestamp=@%d" % (now - 896), "", "Id=scan.service", "Description=Scan the library",
            "ActiveState=activating", "SubState=start", "Result=success", "ExecMainStartTimestamp=@%d" % (now - 120), ""])
        history = {"backup.service": [{"start": now - 86400 * 2 - 600, "end": now - 86400 * 2 - 500, "ok": True, "result": None},
                                      {"start": now - 86400 - 600, "end": now - 86400 - 598, "ok": False, "result": "exit-code"},
                                      {"start": now - 600, "end": now - 598, "ok": False, "result": "exit-code"}],
                   "scan.service": [{"start": now - 3720, "end": now - 3600, "ok": True, "result": None}]}

        def command(arguments, timeout=4):
            if "list-timers" in arguments:
                return json.dumps(timers) if "--user" not in arguments else ""
            if "show" in arguments:
                return show if "--user" not in arguments else ""
            return ""

        windows = []

        def runs(units, user, since):
            windows.append((sorted(units), now - since))
            return {unit: history[unit] for unit in units if unit in history}

        with patch.object(probe, "command", side_effect=command), patch.object(probe, "job_runs", side_effect=runs), \
                patch.object(probe, "run_output", return_value=["rsync: connection refused"]):
            found = {job["id"]: job for job in probe.systemd_jobs(now=now)}
        # The journal is read for the user's own jobs only (the distribution's ran well), each over a window to suit it.
        self.assertEqual(sorted(windows), [(["backup.service"], probe.JOB_HISTORY_SECONDS), (["scan.service"], 3 * 3600)])
        backup = found["backup.service"]
        self.assertEqual((backup["name"], backup["own"], backup["state"], backup["streak"], backup["exit"]),
                         ("Nightly backup", True, "failed", 2, 1))
        self.assertEqual(backup["last_success"], now - 86400 * 2 - 500)
        self.assertEqual(backup["reason"], "rsync: connection refused")
        self.assertEqual(backup["usual"], 100)
        self.assertEqual(found["man-db.service"]["state"], "ok")
        self.assertFalse(found["man-db.service"]["own"])
        self.assertEqual(found["man-db.service"]["seconds"], 4)
        self.assertEqual(found["scan.service"]["running"], now - 120)
        self.assertEqual(found["scan.service"]["schedule"]["every"], 3600)

    def test_next_launchd_calendar_run(self):
        now = time.mktime((2026, 12, 6, 21, 50, 0, 0, 0, -1))  # a Sunday
        self.assertEqual(probe.calendar_next({"Minute": 44}, now), time.mktime((2026, 12, 6, 22, 44, 0, 0, 0, -1)))
        self.assertEqual(probe.calendar_next({"Hour": 3, "Minute": 30}, now), time.mktime((2026, 12, 7, 3, 30, 0, 0, 0, -1)))
        self.assertEqual(probe.calendar_next([{"Weekday": 3, "Hour": 9, "Minute": 0}, {"Hour": 23, "Minute": 0}], now),
                         time.mktime((2026, 12, 6, 23, 0, 0, 0, 0, -1)))
        self.assertEqual(probe.calendar_next({"Weekday": 0, "Hour": 4, "Minute": 30}, now), time.mktime((2026, 12, 13, 4, 30, 0, 0, 0, -1)))
        self.assertEqual(probe.calendar_next({"Day": 1, "Hour": 0, "Minute": 0}, now), time.mktime((2027, 1, 1, 0, 0, 0, 0, 0, -1)))

    def test_launchd_agents(self):
        now = time.time()
        with tempfile.TemporaryDirectory() as folder:
            agents = Path(folder, "LaunchAgents")
            agents.mkdir()
            logs = Path(folder, "logs")
            logs.mkdir()
            (logs / "fetch.err").write_text("x" * 9000 + "\nTraceback (most recent call last):\n  File \"f.py\"\nfeed.Down: the shop is down\n")
            (logs / "old.err").write_text("ValueError: from last spring\n")
            (logs / "fetch.out").write_text('{"started": 1}\n')
            plans = {"com.example.fetch": {"StartCalendarInterval": {"Minute": 44}, "StandardErrorPath": str(logs / "fetch.err"),
                                           "StandardOutPath": str(logs / "fetch.out")},
                     "com.example.sync": {"StartInterval": 1800},
                     "com.example.tunnel": {"KeepAlive": True},
                     "com.example.off": {"StartInterval": 600}}
            for label, plan in plans.items():
                with open(agents / (label + ".plist"), "wb") as stream:
                    plistlib.dump({"Label": label, "ProgramArguments": ["/bin/true"], **plan}, stream)
            (agents / "broken.plist").write_text("not a plist")
            listing = "PID\tStatus\tLabel\n-\t1\tcom.example.fetch\n4242\t0\tcom.example.sync\n77\t0\tcom.example.tunnel\n"
            with patch.object(probe, "command", return_value=listing):
                found = {job["id"]: job for job in probe.launchd_jobs(agents, now=now)}
        self.assertEqual(set(found), {"com.example.fetch", "com.example.sync", "com.example.off"})
        fetch = found["com.example.fetch"]
        self.assertEqual((fetch["state"], fetch["exit"], fetch["reason"]), ("failed", 1, "feed.Down: the shop is down"))
        self.assertTrue(fetch["scheduled"])
        self.assertTrue(found["com.example.sync"]["running"])
        self.assertFalse(found["com.example.off"]["scheduled"])
        self.assertEqual(found["com.example.off"]["state"], "unknown")


class WordingTests(unittest.TestCase):
    def test_calendar_expressions(self):
        cases = {"*-*-* 03:30:00": "Daily at 03:30", "*-*-* 00,12:00:00": "Daily at 00:00 and 12:00",
                 "*-*-* *:00:00": "Hourly at :00", "*-*-* *:00/15:00": "Every 15 min",
                 "*-*-* 07..23:30:00": "Hourly at :30 from 07:30 to 23:30", "Sun *-*-* 04:30:00": "Sundays at 04:30",
                 "Mon,Thu *-*-* 09:00:00": "Mondays and Thursdays at 09:00", "Mon..Fri *-*-* 08:15:00": "Monday to Friday at 08:15",
                 "*-*-01 00:00:00": "Monthly on the 1st at 00:00", "*-*-* 07:00:00 Europe/Athens": "Daily at 07:00",
                 "*-02-29 00:00:00": "*-02-29 00:00:00", "*-*-* *:*:00": "Every minute"}
        for expression, words in cases.items():
            self.assertEqual(jobs.calendar_text(expression), words, expression)

    def test_launchd_and_intervals(self):
        self.assertEqual(jobs.launchd_text({"Minute": 44}), "Hourly at :44")
        self.assertEqual(jobs.launchd_text({"Hour": 3, "Minute": 30}), "Daily at 03:30")
        self.assertEqual(jobs.launchd_text({"Weekday": 0, "Hour": 4, "Minute": 30}), "Sundays at 04:30")
        self.assertEqual(jobs.launchd_text({"Day": 2, "Hour": 1, "Minute": 0}), "Monthly on the 2nd at 01:00")
        self.assertEqual([jobs.every_text(seconds) for seconds in (15, 60, 120, 3600, 3623, 21600, 86400, 604800)],
                         ["Every 15 s", "Every minute", "Every 2 min", "Every hour", "Every hour", "Every 6 h", "Every day", "Every week"])
        job = {"scope": "system", "schedule": {"calendar": ["*-*-* 03:30:00"], "every": None, "after_start": False}}
        self.assertEqual(jobs.schedule_text(job), "Daily at 03:30")
        self.assertEqual(jobs.schedule_text({"schedule": {"calendar": [], "every": None, "after_start": True}}), "Once after start-up")
        self.assertEqual(jobs.schedule_text({"schedule": {}}), "On demand")

    def test_titles(self):
        self.assertEqual(jobs.title({"scope": "launchd", "name": "com.example.kalathi-preview.refresh"}), "kalathi-preview.refresh")
        self.assertEqual(jobs.title({"scope": "system", "name": "backup.service"}), "backup")
        self.assertFalse(jobs.own({"own": True, "timer": "omarchy-shutdown-ramfs.timer"}))
        self.assertTrue(jobs.own({"own": True, "timer": "backup.timer"}))

    def test_outcomes(self):
        now = time.mktime((2026, 12, 6, 21, 0, 0, 0, 0, -1))
        failed = {"state": "failed", "ended": now - 3600 * 17, "exit": 1, "streak": 5, "last_success": now - 6 * 86400,
                  "scope": "system", "scheduled": True}
        self.assertEqual(jobs.outcome_text(failed, now), "Failed today at 04:00 (exit status 1) · 5 runs in a row · last good run Mon at 21:00")
        never = dict(failed, last_success=None, failing_since=now - 60 * 86400, streak=130, streak_capped=False)
        self.assertIn("130 runs in a row · no good run since at least 7 Oct", jobs.outcome_text(never, now))
        ok = {"state": "ok", "ended": now - 600, "seconds": 372, "scope": "system"}
        self.assertEqual(jobs.outcome_text(ok, now), "Succeeded today at 20:50 · took 6 min")
        running = {"state": "ok", "running": now - 5 * 3600, "usual": 3600, "scope": "system"}
        self.assertEqual(jobs.outcome_text(running, now), "Running for 5 h (started today at 16:00) · usually takes 1 h")
        self.assertTrue(jobs.running_long(running, now))
        self.assertFalse(jobs.running_long(dict(running, running=now - 2 * 3600), now))
        self.assertEqual(jobs.outcome_text({"state": "ok", "ended": now - 60, "scope": "launchd"}, now), "Last wrote its log today at 20:59")
        self.assertEqual(jobs.outcome_text({"scheduled": False, "scope": "launchd"}, now), "Not loaded")
        self.assertEqual(jobs.outcome_text({"state": "unknown", "last": now - 86400, "scope": "system"}, now),
                         "Last ran yesterday at 21:00 · result not recorded")
        self.assertIsNone(jobs.next_text({"next": now + 20, "schedule": {"every": 20}}, now))
        self.assertEqual(jobs.next_text({"next": now + 3600, "schedule": {"calendar": []}}, now), "next today at 22:00")

    def test_long_reasons_end_at_a_word(self):
        text = jobs.reason({"state": "failed", "reason": "word " * 80})
        self.assertTrue(text.endswith("word…") and len(text) <= jobs.MAX_REASON + 1)
        self.assertIsNone(jobs.reason({"state": "ok", "reason": "old"}))


class AlertTests(unittest.TestCase):
    def setUp(self):
        self.now = time.time()
        self.failed = {"id": "backup.service", "name": "Nightly backup", "scope": "system", "state": "failed", "scheduled": True,
                       "ended": self.now - 3600, "streak": 1, "schedule": {"calendar": ["*-*-* 03:30:00"], "every": None}}

    def test_a_failed_job_alerts_once_in_the_same_words(self):
        snapshot = {"status": "online", "scheduled_jobs": [self.failed, dict(self.failed, id="ok.service", state="ok")]}
        self.assertIn("Scheduled job failed: Nightly backup", issues(snapshot))
        later = dict(self.failed, ended=self.now - 60, streak=4)
        self.assertEqual(jobs.issues({"scheduled_jobs": [later]}), jobs.issues(snapshot))

    def test_a_retry_in_progress_is_not_a_failure_yet(self):
        for running in (self.now - 30, True):
            retry = dict(self.failed, running=running)
            self.assertEqual(jobs.issues({"scheduled_jobs": [retry]}), [])
            self.assertEqual(jobs.tone(retry, now=self.now), "accent")
            self.assertTrue(jobs.unwarned(retry, self.now).startswith("Running again"))
        # A job that runs every minute stays a problem through its runs, or it would alert again every minute.
        constant = dict(self.failed, running=self.now - 10, streak=40, schedule={"calendar": [], "every": 60})
        self.assertEqual(len(jobs.issues({"scheduled_jobs": [constant]})), 1)

    def test_what_does_not_alert(self):
        self.assertEqual(jobs.issues({"scheduled_jobs": [self.failed], "quiet_jobs": ["backup.service"]}), [])
        self.assertEqual(jobs.issues({"scheduled_jobs": [dict(self.failed, scheduled=False)]}), [])
        self.assertEqual(jobs.issues({"scheduled_jobs": [dict(self.failed, ended=self.now - 8 * 86400)]}), [])
        frequent = dict(self.failed, schedule={"calendar": [], "every": 60})
        self.assertEqual(jobs.issues({"scheduled_jobs": [frequent]}), [])
        self.assertEqual(len(jobs.issues({"scheduled_jobs": [dict(frequent, streak=2)]})), 1)
        self.assertEqual(jobs.issues({"scheduled_jobs": "nonsense"}), [])

    def test_fleet_table(self):
        hosts = [{"id": "a", "name": "A", "quiet_jobs": ["quiet.service"]}, {"id": "b", "name": "B"}]
        views = {"a": {"status": "online", "scheduled_jobs": [dict(self.failed, own=True),
                                                              dict(self.failed, id="quiet.service", own=True),
                                                              {"id": "man-db.service", "state": "ok", "own": False,
                                                               "next": self.now + 600, "scheduled": True}]},
                 "b": {"status": "online", "scheduled_jobs": [{"id": "sync", "scope": "launchd", "own": True, "state": "ok",
                                                               "next": self.now + 300, "scheduled": True, "name": "com.example.sync"}]}}
        table = jobs.fleet(hosts, views, self.now)
        self.assertEqual({key: table["counts"][key] for key in ("ok", "failed", "quiet", "own", "due")},
                         {"ok": 2, "failed": 1, "quiet": 1, "own": 3, "due": 2})
        self.assertEqual(table["computers"], 2)
        self.assertEqual(table["next"]["job"]["id"], "sync")
        self.assertEqual(jobs.headline(table), ("1 scheduled job is failing", "attention"))
        self.assertEqual(jobs.summary(table, self.now), "1 failing")
        self.assertEqual(jobs.headline(jobs.fleet(hosts, {}, self.now)), ("No scheduled jobs found", "quiet"))
        away = jobs.fleet(hosts, {"a": dict(views["a"], cached=True)}, self.now)
        self.assertEqual((away["counts"]["failed"], away["counts"]["quiet"]), (0, 2))


class SettingsAndFeedTests(unittest.TestCase):
    def test_quiet_jobs_setting(self):
        base = {"version": 1, "hosts": [{"id": "server", "name": "Server", "alias": "server"}]}
        for good in (["chrissrv-backup.service"], ["com.example.agent"], ["user\\x2dsync.service"], []):
            base["hosts"][0]["quiet_jobs"] = good
            config.validate(base)
        for bad in ("backup.service", ["a b"], [7], ["x"] * 81):
            base["hosts"][0]["quiet_jobs"] = bad
            with self.assertRaises(ValueError):
                config.validate(base)

    def test_feed_carries_own_and_failed_jobs_without_home_folders(self):
        now = time.time()
        data = {"status": "online", "quiet_jobs": [], "scheduled_jobs": [
            {"id": "backup.service", "name": "Back up /home/example", "scope": "system", "own": True, "state": "failed",
             "scheduled": True, "ended": now - 60, "last": now - 70, "next": now + 3600, "streak": 2,
             "reason": "rsync: /home/example/photos: Permission denied", "schedule": {"calendar": ["*-*-* 03:30:00"]}},
            {"id": "man-db.service", "name": "Daily man-db regeneration", "scope": "system", "own": False, "state": "ok",
             "scheduled": True, "schedule": {"calendar": ["*-*-* 00:00:00"]}}]}
        rows = mobile_feed.scheduled_jobs(data, now)
        self.assertEqual(len(rows), 1)
        row = rows[0]
        self.assertEqual((row["name"], row["state"], row["alerting"], row["failuresInARow"], row["schedule"]),
                         ("Back up /home/[user]", "failed", True, 2, "Daily at 03:30"))
        self.assertEqual(row["reason"], "rsync: /home/[user]/photos: Permission denied")
        self.assertTrue(row["custom"])
        self.assertTrue(row["scheduled"])
        data["quiet_jobs"] = ["backup.service"]
        data["scheduled_jobs"][0].update(reason="Authorization header rejected")
        data["scheduled_jobs"][1].update(state="failed", ended=now - 15, result="dependency")
        system, muted = mobile_feed.scheduled_jobs(data, now)
        self.assertFalse(system["custom"])
        self.assertTrue(system["alerting"])
        self.assertIn("mount", system["reason"])
        self.assertNotIn("reason", muted)
        self.assertTrue(muted["quiet"])
        self.assertFalse(muted["alerting"])
        self.assertIsNone(mobile_feed.scheduled_jobs({"status": "online"}, now))


if __name__ == "__main__":
    unittest.main()
