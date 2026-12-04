import tempfile
import time
import unittest
from pathlib import Path

from fleetlight import mobile_feed, timeline
from fleetlight.monitor import History

NOW = 1_795_000_000.0
NAMES = {"desk": "Desk", "server": "Server", "lab": "Lab"}


def online(ident, **extra):
    return {"id": ident, "status": "online", "checked_at": NOW, "uptime": 3600, "boot_id": "boot-1",
            "disk_percent": 30, "memory_percent": 40, **extra}


def journal():
    return timeline.Journal(persist=False)


class CrashWordingTests(unittest.TestCase):
    def test_a_signal_is_said_in_plain_words(self):
        self.assertEqual(timeline.crash_reason(6), "stopped itself (abort)")
        self.assertEqual(timeline.crash_reason(11), "invalid memory access")
        self.assertEqual(timeline.crash_reason(42), "signal 42")
        self.assertIsNone(timeline.crash_reason(None))

    def test_where_it_was_started(self):
        self.assertEqual(timeline.crash_origin("session-1752.scope"), "a login session (terminal or SSH)")
        self.assertEqual(timeline.crash_origin("browser-prewarm.service"), "browser-prewarm.service")
        self.assertEqual(timeline.crash_origin("app-Hyprland-brave@a1b2.scope"), "the desktop (Hyprland-brave)")
        self.assertIsNone(timeline.crash_origin(None))

    def test_a_long_or_quoted_command_is_made_readable(self):
        self.assertEqual(timeline.crash_command("$'/usr/lib/browser --type=renderer'"), "/usr/lib/browser --type=renderer")
        long = timeline.crash_command("tool " + "x" * 400)
        self.assertEqual(len(long), 160)
        self.assertTrue(long.endswith("…"))
        self.assertIsNone(timeline.crash_command("  "))

    def test_one_program_doing_two_things_is_two_groups(self):
        items = [{"at": NOW - 10, "name": "shell", "signal": 6, "command": "shell -p cover.qml", "unit": "session-3.scope"},
                 {"at": NOW - 9, "name": "shell", "signal": 6, "command": "/usr/bin/shell", "unit": "session-3.scope"},
                 {"at": NOW - 500, "name": "shell", "signal": 6, "command": "shell -p cover.qml", "unit": "session-2.scope"}]
        groups = timeline.crash_groups(items)
        self.assertEqual([(group["command"], group["count"]) for group in groups],
                         [("/usr/bin/shell", 1), ("shell -p cover.qml", 2)])
        self.assertEqual(timeline.crash_cause(groups[1]),
                         "stopped itself (abort) · shell -p cover.qml · from a login session (terminal or SSH)")

    def test_a_crash_that_names_only_the_program_has_no_cause(self):
        group = timeline.crash_groups([{"at": NOW, "name": "tool", "signal": None}])[0]
        self.assertEqual(timeline.crash_cause(group), "")

    def test_the_copied_report_says_what_and_where(self):
        group = timeline.crash_groups([{"at": NOW - 60, "name": "shell", "signal": 6, "command": "shell -p cover.qml",
                                        "unit": "session-3.scope"}, {"at": NOW, "name": "shell", "signal": 6,
                                                                     "command": "shell -p cover.qml", "unit": "session-4.scope"}])[0]
        report = timeline.crash_report("Desk", "Omarchy 4.6", group)
        self.assertIn("shell crashed on Desk (Omarchy 4.6)", report)
        self.assertIn("Times: 2, ", report)
        self.assertIn("It was running: shell -p cover.qml", report)
        self.assertIn("Started from: a login session", report)


class JournalTests(unittest.TestCase):
    def test_the_first_check_of_a_computer_writes_down_no_problems(self):
        store = journal()
        store.observe(online("desk", disk_percent=95), NOW)
        self.assertEqual(store.entries, [])

    def test_a_problem_begins_and_clears(self):
        store = journal()
        store.observe(online("desk"), NOW)
        store.observe(online("desk", disk_percent=95), NOW + 60)
        store.observe(online("desk", disk_percent=95), NOW + 120)
        store.observe(online("desk"), NOW + 180)
        self.assertEqual([(entry["kind"], entry["title"]) for entry in store.entries],
                         [("problem", "Root disk is nearly full"), ("cleared", "Healthy again")])
        self.assertEqual(store.entries[1]["detail"], "Cleared: Root disk is nearly full")

    def test_a_figure_moving_is_not_a_new_problem(self):
        store = journal()
        store.observe(online("desk"), NOW)
        for step, percent in enumerate((91, 93, 96)):
            store.observe(online("desk", memory_filesystems=[{"mount": "/run", "percent": percent}]), NOW + 60 * step)
        self.assertEqual([entry["title"] for entry in store.entries], ["/run is 91% full (memory-backed)"])

    def test_one_of_two_problems_clearing_is_named(self):
        store = journal()
        store.observe(online("desk"), NOW)
        store.observe(online("desk", disk_percent=95, memory_percent=97), NOW + 60)
        store.observe(online("desk", disk_percent=95), NOW + 120)
        self.assertEqual(store.entries[-1]["title"], "Cleared: Memory usage is high")

    def test_going_away_and_coming_back(self):
        store = journal()
        store.observe(online("desk"), NOW)
        store.observe({"id": "desk", "status": "offline", "error": "SSH connection unavailable"}, NOW + 60)
        store.observe({"id": "desk", "status": "offline", "error": "SSH connection unavailable"}, NOW + 120)
        store.observe(online("desk"), NOW + 7260)
        self.assertEqual([(entry["kind"], entry["title"], entry.get("detail")) for entry in store.entries],
                         [("offline", "Went offline", "SSH connection unavailable"), ("online", "Back online", "After 2 h")])

    def test_a_computer_first_seen_offline_says_nothing(self):
        store = journal()
        store.observe({"id": "desk", "status": "offline", "error": "SSH connection unavailable"}, NOW)
        self.assertEqual(store.entries, [])

    def test_a_restart_is_dated_at_the_boot(self):
        store = journal()
        store.observe(online("desk", uptime=86400), NOW)
        store.observe(online("desk", uptime=86460), NOW + 60)
        later = NOW + 7200
        store.observe({**online("desk", uptime=600, boot_id="boot-2"), "checked_at": later}, later)
        self.assertEqual([(entry["kind"], entry["time"]) for entry in store.entries], [("restart", later - 600)])
        self.assertEqual(store.entries[0]["detail"], "The start before this one was 25 h earlier")

    def test_each_crash_is_written_once_with_its_cause(self):
        store = journal()
        crashes = {"since": NOW - 9000, "items": [{"at": NOW - 300, "name": "shell", "signal": 6,
                                                    "command": "shell -p cover.qml", "unit": "session-3.scope"}]}
        store.observe(online("desk", crashes=crashes), NOW)
        store.observe(online("desk", crashes=crashes), NOW + 60)
        self.assertEqual([(entry["kind"], entry["title"], entry["time"]) for entry in store.entries],
                         [("crash", "shell crashed", NOW - 300)])
        self.assertEqual(store.entries[0]["detail"],
                         "stopped itself (abort) · shell -p cover.qml · from a login session (terminal or SSH)")

    def test_crash_lines_do_not_count_as_problems(self):
        store = journal()
        store.observe(online("desk"), NOW)
        crashes = {"since": NOW - 9000, "items": [{"at": NOW + 30, "name": "shell", "signal": 6}]}
        store.observe(online("desk", crashes=crashes), NOW + 60)
        self.assertEqual([entry["kind"] for entry in store.entries], ["crash"])

    def test_installs_are_added_once(self):
        store = journal()
        records = {"desk": [{"kind": "claude", "state": "succeeded", "finished_at": NOW - 100, "changes": ["Claude CLI 1.0 → 1.1"]},
                            {"kind": "system", "state": "succeeded", "finished_at": NOW - 200,
                             "changes": ["a 1 -> 2", "b 1 -> 2", "c 1 -> 2", "d 1 -> 2", "e 1 -> 2"]},
                            {"kind": "cli", "state": "failed", "finished_at": NOW - 50, "phase": "Download failed"},
                            {"kind": "unknown", "state": "succeeded", "finished_at": NOW - 50},
                            {"kind": "claude", "state": "succeeded", "finished_at": NOW - 30 * 86400, "changes": []}]}
        names = {"claude": "Claude CLI", "cli": "Codex CLI", "system": "Linux packages"}
        store.add_installs(records, names, NOW)
        store.add_installs(records, names, NOW)
        found = sorted((entry["kind"], entry["title"], entry.get("detail", "")) for entry in store.entries)
        self.assertEqual(found, [("install", "5 packages updated", "a 1 → 2, b 1 → 2, c 1 → 2, d 1 → 2 and 1 more"),
                                 ("install", "Claude CLI 1.0 → 1.1", ""),
                                 ("problem", "Codex CLI update failed", "Download failed")])

    def test_it_is_kept_between_runs_and_drops_what_is_old_or_removed(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, "timeline.json")
            store = timeline.Journal(path)
            self.assertTrue(store.new)
            now = time.time()
            store.observe({**online("desk"), "checked_at": now}, now)
            store.add(now - 60, "desk", "crash", "tool crashed", key="k1")
            store.add(now - 60, "gone", "crash", "tool crashed", key="k2")
            store.add(now - 20 * 86400, "desk", "crash", "old crashed", key="k3")
            store.save({"desk"})
            again = timeline.Journal(path)
            self.assertFalse(again.new)
            self.assertEqual([entry["title"] for entry in again.entries], ["tool crashed"])
            self.assertFalse(again.add(now - 60, "desk", "crash", "tool crashed", key="k1"))
            self.assertTrue(again.state["desk"]["online"])

    def test_the_stored_state_does_not_change_while_nothing_does(self):
        store = journal()
        store.observe(online("desk", uptime=1000), NOW)
        store.changed = False
        store.observe({**online("desk", uptime=1061), "checked_at": NOW + 60}, NOW + 60)
        self.assertFalse(store.changed)

    def test_a_new_journal_starts_from_the_saved_status_lines(self):
        store = journal()
        base = time.mktime((2026, 12, 3, 22, 33, 0, 0, 0, -1))
        store.seed([
            {"time": base, "host": "desk", "message": "shell crashed at 22:31"},
            {"time": base + 600, "host": "desk", "message": "shell crashed at 22:31; Root disk is nearly full"},
            {"time": base + 1200, "host": "desk", "message": "SSH connection unavailable"},
            {"time": base + 1800, "host": "desk", "message": "Connection and services healthy"}], base + 3600)
        self.assertEqual([(entry["kind"], entry["title"]) for entry in sorted(store.entries, key=lambda entry: entry["time"])],
                         [("crash", "shell crashed"), ("problem", "Root disk is nearly full"), ("offline", "Went offline"),
                          ("online", "Back online"), ("cleared", "Healthy again")])
        crash = next(entry for entry in store.entries if entry["kind"] == "crash")
        self.assertEqual(time.strftime("%H:%M", time.localtime(crash["time"])), "22:31")
        # The same crash read from the computer afterwards is not a second entry, but it brings its cause.
        self.assertFalse(store.add(crash["time"] + 20, "desk", "crash", "shell crashed", "stopped itself (abort)",
                                   key=timeline.crash_key("desk", "shell", crash["time"] + 20), now=base + 3600))
        self.assertEqual(crash["detail"], "stopped itself (abort)")
        self.assertEqual(sum(entry["kind"] == "crash" for entry in store.entries), 1)


class PageTests(unittest.TestCase):
    def entries(self):
        day = time.mktime((2026, 12, 4, 12, 0, 0, 0, 0, -1))
        return day, [
            {"time": day - 60, "host": "desk", "kind": "install", "title": "Claude CLI 1.0 → 1.1"},
            {"time": day - 90, "host": "server", "kind": "install", "title": "Claude CLI 1.0 → 1.1"},
            {"time": day - 600, "host": "lab", "kind": "crash", "title": "shell crashed", "detail": "abort"},
            {"time": day - 4200, "host": "lab", "kind": "crash", "title": "shell crashed", "detail": "abort"},
            {"time": day - 5000, "host": "desk", "kind": "install", "title": "3 packages updated", "detail": "a, b, c"},
            {"time": day - 5100, "host": "lab", "kind": "install", "title": "3 packages updated", "detail": "a, b, c"},
            {"time": day - 86400, "host": "lab", "kind": "restart", "title": "Restarted"},
            {"time": day - 90000, "host": "server", "kind": "offline", "title": "Went offline"},
            {"time": day - 91000, "host": "server", "kind": "problem", "title": "Root disk is nearly full"}]

    def test_repeats_fold_and_a_release_names_its_computers(self):
        day, entries = self.entries()
        rows = timeline.fold(entries, NAMES)
        self.assertEqual([(row["title"], row["where"], row["times"]) for row in rows[:4]],
                         [("Claude CLI 1.0 → 1.1", "Desk, Server", 1), ("shell crashed", "Lab", 2),
                          ("3 packages updated", "Desk, Lab", 1), ("Restarted", "Lab", 1)])
        self.assertEqual(rows[1]["first"], day - 4200)

    def test_days_are_named(self):
        day, entries = self.entries()
        grouped = timeline.days(timeline.fold(entries, NAMES), day)
        self.assertEqual([(name, len(rows)) for name, rows in grouped], [("Today", 3), ("Yesterday", 3)])
        self.assertEqual(timeline.day_label("2026-11-30", day), "Monday 30 November")

    def test_filters(self):
        day, entries = self.entries()
        self.assertEqual(len(timeline.matching(entries, "crash")), 2)
        self.assertEqual(len(timeline.matching(entries, "connection")), 1)
        self.assertEqual(len(timeline.matching(entries, "all", "lab")), 4)
        self.assertEqual(len(timeline.matching(entries, "install", "lab", day - 3600)), 0)
        self.assertEqual(len(timeline.matching(entries, "problem")), 1)

    def test_the_digest_says_what_happened_in_a_few_words(self):
        day, entries = self.entries()
        self.assertEqual(timeline.digest(entries, day - 6000, NAMES), ["2 crashes on Lab", "4 updates installed"])
        self.assertEqual(timeline.digest(entries, day - 100000, NAMES),
                         ["1 new problem on Server", "2 crashes on Lab", "4 updates installed", "Lab restarted"])
        self.assertEqual(timeline.digest(entries, day + 1, NAMES), [])

    def test_the_sidebar_line(self):
        day, entries = self.entries()
        self.assertEqual(timeline.today_summary(entries, day), "2 crashes · 4 updates today")
        self.assertEqual(timeline.today_summary([], day), "Quiet today")


class FeedTests(unittest.TestCase):
    def test_crashes_installs_and_restarts_reach_the_phone(self):
        hosts = [{"id": "desk", "name": "Desk"}, {"id": "lab", "name": "Lab"}]
        entries = [{"time": NOW - 60, "host": "desk", "kind": "install", "title": "Claude CLI 1.0 → 1.1"},
                   {"time": NOW - 90, "host": "lab", "kind": "install", "title": "Claude CLI 1.0 → 1.1"},
                   {"time": NOW - 600, "host": "lab", "kind": "crash", "title": "shell crashed", "detail": "stopped itself (abort)"},
                   {"time": NOW - 700, "host": "lab", "kind": "crash", "title": "shell crashed", "detail": "stopped itself (abort)"},
                   {"time": NOW - 800, "host": "lab", "kind": "restart", "title": "Restarted"},
                   {"time": NOW - 900, "host": "lab", "kind": "problem", "title": "Root disk is nearly full"},
                   {"time": NOW - 900, "host": "gone", "kind": "crash", "title": "x crashed"}]
        found = mobile_feed.happenings(entries, hosts)
        self.assertEqual([(item["kind"], item["severity"], item["title"], item["hostName"]) for item in found],
                         [("installed", "info", "Claude CLI 1.0 → 1.1", "2 computers"),
                          ("crashed", "warning", "shell crashed 2 times", "Lab"), ("restarted", "info", "Restarted", "Lab")])
        self.assertEqual(found[0]["detail"], "Desk, Lab")
        self.assertEqual(found[1]["detail"], "stopped itself (abort)")
        self.assertEqual(found[1]["startedAt"], mobile_feed.iso(NOW - 600))

    def test_crash_lines_leave_the_status_events_when_the_timeline_sends_them(self):
        hosts = [{"id": "desk", "name": "Desk"}]
        events = [{"time": NOW - 900, "host": "desk", "message": "shell crashed at 10:00"},
                  {"time": NOW - 800, "host": "desk", "message": "shell crashed at 10:00; Root disk is nearly full"},
                  {"time": NOW - 700, "host": "desk", "message": "shell crashed at 10:00"},
                  {"time": NOW - 600, "host": "desk", "message": "Connection and services healthy"}]
        apart = mobile_feed.incidents(events, hosts, True)
        self.assertEqual([(item["kind"], item["title"]) for item in apart],
                         [("recovered", "Healthy again"), ("attention", "Root disk is nearly full")])
        self.assertEqual(len(mobile_feed.incidents(events, hosts)), 4)

    def test_a_crashed_program_carries_its_cause(self):
        found = mobile_feed.stability({"crashes": {"since": NOW - 86400, "items": [
            {"name": "shell", "at": NOW - 60, "signal": 6, "command": "shell -p /home/example/cover.qml", "unit": "session-9.scope"},
            {"name": "tool", "at": NOW - 90}]}}, NOW)
        self.assertEqual(found["crashes"], [
            {"name": "shell", "count": 1, "lastAt": mobile_feed.iso(NOW - 60), "command": "shell -p /home/[user]/cover.qml",
             "origin": "a login session (terminal or SSH)", "reason": "stopped itself (abort)"},
            {"name": "tool", "count": 1, "lastAt": mobile_feed.iso(NOW - 90)}])

    def test_a_computer_that_is_nearly_always_there_is_marked(self):
        store = History("/nonexistent/fleetlight-test/history.json")
        for step in range(100):
            store.series.setdefault("desk", []).append([NOW - 6 * 86400 + step * 5000, 1, 29, 47, 12, 1.5, 52, 2000])
            store.series.setdefault("lap", []).append([NOW - 6 * 86400 + step * 5000, 1 if step % 2 else 0, 29, 47, 12, 1.5, 52, 2000])
        offline = {"id": "desk", "status": "offline", "error": "SSH connection unavailable", "checked_at": NOW}
        self.assertTrue(mobile_feed.host_entry({"id": "desk", "name": "Desk"}, offline, {}, 1, "v", history=store, now=NOW)["usuallyOnline"])
        self.assertFalse(mobile_feed.host_entry({"id": "lap", "name": "Lap"}, {**offline, "id": "lap"}, {}, 1, "v",
                                                history=store, now=NOW)["usuallyOnline"])
        self.assertNotIn("usuallyOnline", mobile_feed.host_entry({"id": "new", "name": "New"}, {}, {}, None, "v", history=store, now=NOW))


if __name__ == "__main__":
    unittest.main()
