"""Alerts that wait: a problem alerts once it has lasted the delay; blips are kept, quietly."""
import time
import unittest
from unittest.mock import patch

from fleetlight import config, mobile_feed, monitor, timeline
from fleetlight.monitor import AlertHold, History, alert_status, hold_note, issues

NOW = 1_795_000_000.0
STALL = {"io": {"full": {"avg60": 40}}}


def online(ident="pop", **extra):
    return {"id": ident, "status": "online", "checked_at": NOW, "os": "Linux", "boot_id": "boot-1", "uptime": 86400,
            "disk_percent": 30, **extra}


def offline(ident="pop"):
    return {"id": ident, "status": "offline", "checked_at": NOW, "error": "SSH connection unavailable"}


def journal():
    store = timeline.Journal(persist=False)
    store.entries, store.state, store.keys = [], {}, {}
    return store


class AlertHoldTests(unittest.TestCase):
    def test_what_the_first_check_finds_is_not_new(self):
        hold = AlertHold(300)
        snapshot = online(pressure=STALL)
        self.assertEqual(hold.observe(snapshot, NOW), [])
        self.assertNotIn("settling", snapshot)
        self.assertEqual(issues(snapshot), ["Disk I/O stalled tasks 40% of the last minute"])

    def test_a_new_problem_settles_then_alerts(self):
        hold = AlertHold(300)
        hold.observe(online(), NOW)
        first = online(pressure=STALL)
        hold.observe(first, NOW + 60)
        self.assertEqual(issues(first), [])
        self.assertEqual(first["settling"], [{"line": "Disk I/O stalled tasks 40% of the last minute", "since": NOW + 60}])
        self.assertEqual(hold_note(first, NOW + 180), "Watching: Disk I/O stalled tasks 40% of the last minute · for 2 min")
        # The figure moving is the same problem; its clock keeps running.
        later = online(pressure={"io": {"full": {"avg60": 55}}})
        hold.observe(later, NOW + 360)
        self.assertEqual(issues(later), ["Disk I/O stalled tasks 55% of the last minute"])
        self.assertNotIn("settling", later)
        self.assertEqual(later["first_seen"], {"Disk I/O stalled tasks 55% of the last minute": NOW + 60})

    def test_a_problem_that_clears_in_time_is_brief(self):
        hold = AlertHold(300)
        hold.observe(online(), NOW)
        hold.observe(online(pressure=STALL), NOW + 60)
        cleared = online()
        brief = hold.observe(cleared, NOW + 180)
        self.assertEqual(brief, [{"title": "Disk I/O stalled tasks 40% of the last minute", "since": NOW + 60,
                                  "until": NOW + 180, "kind": "problem"}])
        self.assertEqual(issues(cleared), [])

    def test_a_confirmed_problem_clearing_is_not_brief(self):
        hold = AlertHold(60)
        hold.observe(online(), NOW)
        hold.observe(online(pressure=STALL), NOW + 60)
        hold.observe(online(pressure=STALL), NOW + 120)
        self.assertEqual(hold.observe(online(), NOW + 180), [])

    def test_crashes_alert_at_once(self):
        hold = AlertHold(300)
        hold.observe(online(), NOW)
        # Crash lines are read against the clock, like the app's.
        crashed = online(crashes={"items": [{"name": "waybar", "at": time.time() - 30}]})
        hold.observe(crashed, NOW + 60)
        self.assertTrue(any("waybar crashed" in line for line in issues(crashed)))
        self.assertNotIn("settling", crashed)

    def test_no_delay_alerts_right_away(self):
        hold = AlertHold(0)
        hold.observe(online(), NOW)
        snapshot = online(pressure=STALL)
        hold.observe(snapshot, NOW + 60)
        self.assertEqual(len(issues(snapshot)), 1)
        gone = offline()
        hold.observe(gone, NOW + 120)
        self.assertNotIn("retrying", gone)
        self.assertEqual(issues(gone), ["SSH connection unavailable"])

    def test_an_unreachable_computer_is_retried_with_its_problems_kept(self):
        hold = AlertHold(300)
        hold.observe(online(disk_percent=95), NOW)
        gone = offline()
        hold.observe(gone, NOW + 60)
        self.assertEqual(gone["retrying"], {"since": NOW + 60, "error": "SSH connection unavailable"})
        self.assertEqual(issues(gone), ["Root disk is nearly full"])
        self.assertEqual(alert_status(gone), "online")
        self.assertEqual(hold_note(gone), "Retrying connection · since " + monitor.clock(NOW + 60))
        still = offline()
        hold.observe(still, NOW + 300)
        self.assertIn("retrying", still)
        confirmed = offline()
        hold.observe(confirmed, NOW + 360)
        self.assertNotIn("retrying", confirmed)
        self.assertEqual(confirmed["unreachable_since"], NOW + 60)
        self.assertEqual(issues(confirmed), ["SSH connection unavailable"])
        # Back after the alert: not brief, the timeline says it went offline and came back.
        self.assertEqual(hold.observe(online(disk_percent=95), NOW + 420), [])

    def test_back_in_time_is_brief_unless_it_restarted(self):
        hold = AlertHold(300)
        hold.observe(online(), NOW)
        hold.observe(offline(), NOW + 60)
        self.assertEqual(hold.observe(online(), NOW + 120),
                         [{"title": "Briefly unreachable", "since": NOW + 60, "until": NOW + 120, "kind": "away"}])
        hold.observe(offline(), NOW + 180)
        self.assertEqual(hold.observe(online(boot_id="boot-2"), NOW + 240), [])

    def test_unreachable_at_the_first_check_is_offline(self):
        gone = offline()
        AlertHold(300).observe(gone, NOW)
        self.assertNotIn("retrying", gone)

    def test_access_errors_do_not_wait(self):
        hold = AlertHold(300)
        hold.observe(online(), NOW)
        denied = {"id": "pop", "status": "access", "checked_at": NOW, "error": "SSH authentication failed"}
        hold.observe(denied, NOW + 60)
        self.assertNotIn("retrying", denied)


class HistoryTests(unittest.TestCase):
    def test_nothing_is_recorded_until_a_problem_alerts(self):
        store = History("/nonexistent/fleetlight-test/history.json")
        store.save = lambda: None
        hold = AlertHold(300)
        healthy = online()
        hold.observe(healthy, NOW)
        gone = offline()
        hold.observe(gone, NOW + 60)
        store.record({"pop": gone}, {"pop": healthy})
        self.assertEqual(store.events, [])
        confirmed = offline()
        hold.observe(confirmed, NOW + 400)
        store.record({"pop": confirmed}, {"pop": gone})
        self.assertEqual([event["message"] for event in store.events], ["SSH connection unavailable"])


class JournalTests(unittest.TestCase):
    def test_brief_entries_are_kept_and_folded_per_problem(self):
        store = journal()
        for start, lasted in ((NOW, 90), (NOW + 600, 200), (NOW + 1200, 30)):
            store.add_brief("pop", {"title": "Disk I/O stalled tasks %d%% of the last minute" % (30 + lasted // 10),
                                    "since": start, "until": start + lasted, "kind": "problem"}, now=NOW + 2000)
        store.add_brief("pop", {"title": "Briefly unreachable", "since": NOW + 50, "until": NOW + 100, "kind": "away"},
                        now=NOW + 2000)
        details = sorted(entry["detail"] for entry in store.entries)
        self.assertEqual(details, ["Back within a minute, before it alerted", "Cleared after 1 min, before it alerted",
                                   "Cleared after 3 min, before it alerted", "Cleared within a minute, before it alerted"])
        rows = timeline.fold(store.entries, {"pop": "Pop"})
        self.assertEqual(len(rows), 2)
        stalls = next(row for row in rows if row["title"].startswith("Disk"))
        self.assertEqual(timeline.brief_text(stalls)[1], "3 times, each cleared before it alerted")
        self.assertEqual(timeline.counts(store.entries)["problem"], 0)
        self.assertIn("brief", dict((key, kinds) for key, _, kinds in timeline.FILTERS)["problem"])

    def test_retrying_changes_nothing_and_offline_is_stamped_when_it_began(self):
        store = journal()
        hold = AlertHold(300)
        healthy = online()
        hold.observe(healthy, NOW)
        store.observe(healthy, now=NOW)
        gone = offline()
        hold.observe(gone, NOW + 60)
        store.observe(gone, now=NOW + 60)
        self.assertEqual(store.entries, [])
        confirmed = offline()
        hold.observe(confirmed, NOW + 400)
        store.observe(confirmed, now=NOW + 400)
        self.assertEqual([(entry["kind"], entry["time"]) for entry in store.entries], [("offline", NOW + 60)])

    def test_a_problem_is_stamped_when_it_began(self):
        store = journal()
        hold = AlertHold(120)
        for moment, snapshot in ((NOW, online()), (NOW + 60, online(pressure=STALL)), (NOW + 200, online(pressure=STALL))):
            hold.observe(snapshot, moment)
            store.observe(snapshot, now=moment)
        self.assertEqual([(entry["kind"], entry["time"]) for entry in store.entries], [("problem", NOW + 60)])


class FeedTests(unittest.TestCase):
    def fleet(self):
        return {"version": 1, "mobile_feed": True, "hosts": [
            {"id": "desk", "name": "Desk", "local": True}, {"id": "pop", "name": "Pop", "alias": "pop"}]}

    def test_settling_reachability_and_brief_reach_the_phone(self):
        hold = AlertHold(300)
        desk, pop = online("desk"), online("pop")
        hold.observe(desk, NOW - 600)
        hold.observe(pop, NOW - 600)
        stalled = online("desk", pressure=STALL)
        hold.observe(stalled, NOW - 120)
        gone = offline("pop")
        hold.observe(gone, NOW - 60)
        store = journal()
        store.add_brief("pop", {"title": "Briefly unreachable", "since": NOW - 3000, "until": NOW - 2950, "kind": "away"},
                        now=NOW)
        history = History("/nonexistent/fleetlight-test/history.json")
        feed = mobile_feed.document(self.fleet(), {"desk": stalled, "pop": gone}, {}, history, "0.18.0", now=NOW,
                                    last_seen={"pop": pop}, journal=store.entries, alert_after=300)
        self.assertEqual(feed["alertHoldSeconds"], 300)
        desk_entry, pop_entry = feed["hosts"]
        self.assertEqual(desk_entry["state"], "online")
        self.assertEqual(desk_entry["warnings"], [])
        self.assertEqual(desk_entry["settling"], [{"title": "Disk I/O stalled tasks 40% of the last minute",
                                                   "since": mobile_feed.iso(NOW - 120)}])
        self.assertEqual(pop_entry["state"], "online")
        self.assertEqual(pop_entry["reachability"], {"state": "retrying", "since": mobile_feed.iso(NOW - 60),
                                                     "detail": "SSH connection unavailable"})
        self.assertEqual(feed["summary"]["offline"], 0)
        brief = [item for item in feed["incidents"] if item["kind"] == "brief"]
        self.assertEqual(brief, [{"id": "pop-brief-" + str(int((NOW - 3000) * 1000)), "hostId": "pop", "hostName": "Pop",
                                  "kind": "brief", "severity": "info", "title": "Briefly unreachable",
                                  "detail": "Back within a minute, before it alerted",
                                  "startedAt": mobile_feed.iso(NOW - 3000)}])

    def test_an_older_setting_sends_no_delay(self):
        history = History("/nonexistent/fleetlight-test/history.json")
        feed = mobile_feed.document(self.fleet(), {"desk": online("desk")}, {}, history, "0.18.0", now=NOW)
        self.assertNotIn("alertHoldSeconds", feed)
        self.assertEqual(mobile_feed.document(self.fleet(), {"desk": online("desk")}, {}, history, "0.18.0", now=NOW,
                                              alert_after=0)["alertHoldSeconds"], 0)


class ConfigTests(unittest.TestCase):
    def test_the_delay_setting(self):
        base = {"version": 1, "hosts": [{"id": "desk", "name": "Desk", "local": True}]}
        self.assertEqual(config.alert_after(base), 300)
        self.assertEqual(config.alert_after({**base, "alert_after_seconds": 60}), 60)
        self.assertEqual(config.alert_after({**base, "alert_after_seconds": 61}), 300)
        config.validate({**base, "alert_after_seconds": 0})
        with self.assertRaises(ValueError):
            config.validate({**base, "alert_after_seconds": 45})


class RetryTests(unittest.TestCase):
    host = {"id": "pop", "name": "Pop", "alias": "pop"}

    def test_a_failed_connection_is_tried_once_more(self):
        results = [(255, "", "ssh: connect to host pop port 22: Connection timed out"),
                   (0, "FLEETLIGHT_V1={}", "")]
        pauses = []

        def run(argv, timeout=25):
            return results.pop(0)

        with patch.object(monitor, "run_process", run), patch.object(monitor.uuid, "uuid4") as nonce:
            nonce.return_value.hex = "n"
            results[1] = (0, 'FLEETLIGHT_V1={"nonce": "n", "schema": 1}', "")
            snapshot = monitor.probe_host(self.host, pause=pauses.append)
        self.assertEqual(snapshot["status"], "online")
        self.assertEqual(pauses, [monitor.RETRY_PAUSE])

    def test_refused_access_is_not_retried(self):
        calls = []

        def run(argv, timeout=25):
            calls.append(argv)
            return 255, "", "Permission denied (publickey)."

        with patch.object(monitor, "run_process", run):
            snapshot = monitor.probe_host(self.host, pause=lambda _: None)
        self.assertEqual((snapshot["status"], len(calls)), ("access", 1))


if __name__ == "__main__":
    unittest.main()
