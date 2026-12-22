import json
import os
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

from fleetlight import probe
from fleetlight.monitor import OomWatch, crash_issues, io_background, io_background_note, issues, presence_summary, pressure_issues


class PresenceSummaryTests(unittest.TestCase):
    def test_stream_wins_over_a_locked_desktop(self):
        text, in_use = presence_summary({"desktop": "Hyprland", "locked": True,
                                         "stream": {"streaming": True, "since": time.time()}})
        self.assertTrue(text.startswith("Streaming to Moonlight since "))
        self.assertTrue(in_use)

    def test_unlocked_hyprland_counts_as_in_use(self):
        self.assertEqual(presence_summary({"desktop": "wayland", "locked": False, "displays_off": False}), ("Desktop unlocked", True))

    def test_idle_locked_and_displays_off(self):
        self.assertEqual(presence_summary({"desktop": "macOS", "locked": True, "idle_seconds": 1751}), ("Locked · idle 29 min", False))
        self.assertEqual(presence_summary({"desktop": "cinnamon", "idle_seconds": 806300}), ("Idle 9 d", False))
        self.assertEqual(presence_summary({"desktop": "Hyprland", "displays_off": True}), ("Displays off", False))
        self.assertEqual(presence_summary({"desktop": "macOS", "idle_seconds": 30}), ("In use", True))

    def test_remote_viewers_and_terminals(self):
        self.assertEqual(presence_summary({"desktop": "macOS", "locked": True, "remote_desktop": [{"kind": "Screen Sharing", "from": "192.0.2.20"}]}),
                         ("Screen Sharing viewer connected from 192.0.2.20", True))
        self.assertEqual(presence_summary({"desktop": None, "terminals": [{"from": "laptop"}]}), ("SSH terminal from laptop", True))
        self.assertEqual(presence_summary({"desktop": None, "remote_sessions": [{"kind": "RDP"}]}),
                         ("Remote desktop session open, no viewer", False))
        self.assertEqual(presence_summary(None), (None, False))


class CrashIssueTests(unittest.TestCase):
    def test_recent_crashes_name_the_latest_time_per_program(self):
        now = 1_800_000_000
        crashes = {"items": [{"at": now - 60, "name": "adb"}, {"at": now - 7200, "name": "adb"},
                             {"at": now - 3 * 86400, "name": "old"}]}
        found = crash_issues(crashes, now=now)
        self.assertEqual(len(found), 1)
        self.assertTrue(found[0].startswith("adb crashed at "))
        # Ageing out the older adb crash does not change the line, so no new notification fires.
        self.assertEqual(crash_issues({"items": crashes["items"][:1]}, now=now), found)

    def test_dismissed_crashes_stop_alerting_until_a_new_one(self):
        now = 1_800_000_000
        crashes = {"items": [{"at": now - 600, "name": "CodexBarWidget"}, {"at": now - 1200, "name": "adb"}]}
        self.assertEqual(crash_issues(crashes, [now - 900], now=now, seen_until=now - 300), [])
        later = {"items": [{"at": now - 60, "name": "CodexBarWidget"}] + crashes["items"]}
        self.assertEqual(len(crash_issues(later, now=now, seen_until=now - 300)), 1)
        recent = {"items": [{"at": time.time() - 600, "name": "adb"}]}
        self.assertEqual(len(issues({"status": "online", "crashes": recent})), 1)
        self.assertEqual(issues({"status": "online", "crashes": recent, "crashes_seen_until": time.time() - 60}), [])

    def test_many_programs_collapse(self):
        now = 1_800_000_000
        items = [{"at": now - index, "name": "p%d" % index} for index in range(5)]
        found = crash_issues({"items": items}, now=now)
        self.assertEqual(found[-1], "2 more programs crashed today")

    def test_oom_watch_only_alerts_on_increases(self):
        watch = OomWatch()
        base = {"id": "a", "status": "online", "crashes": {"since": 1, "oom_kills": 3}}
        self.assertEqual(watch.observe(base, now=100), [])
        self.assertEqual(watch.observe({**base, "crashes": {"since": 1, "oom_kills": 4}}, now=200), [200])
        snapshot = {**base, "crashes": {"since": 1, "oom_kills": 4}, "oom_events": [time.time() - 60]}
        self.assertIn("Out of memory", issues(snapshot)[-1])
        # A new boot starts over.
        self.assertEqual(watch.observe({**base, "crashes": {"since": 2, "oom_kills": 0}}, now=300), [])


class PressureTests(unittest.TestCase):
    def test_thresholds(self):
        quiet = {"some": {"avg60": 1.0, "avg300": 1.0}, "full": {"avg60": 0.0}}
        self.assertEqual(pressure_issues({"cpu": quiet, "memory": quiet, "io": quiet}), [])
        found = pressure_issues({"memory": {"some": {"avg60": 30}, "full": {"avg60": 12.4}},
                                 "cpu": {"some": {"avg300": 85}}})
        self.assertEqual(found, ["Memory is thrashing: tasks stalled 12% of the last minute",
                                 "CPU is saturated: tasks waited 85% of the last 5 minutes"])
        self.assertEqual(pressure_issues({"memory_level": "critical"}), ["Memory pressure is critical"])
        self.assertEqual(pressure_issues({"memory_level": "warning"}), [])

    def test_probe_parses_psi_files(self):
        files = {"/proc/pressure/cpu": "some avg10=1.50 avg60=2.25 avg300=0.10 total=5\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n",
                 "/proc/pressure/memory": "some avg10=0.00 avg60=0.40 avg300=0.20 total=9\nfull avg10=0.00 avg60=0.30 avg300=0.10 total=8\n"}
        with patch.object(probe, "text", side_effect=lambda path: files.get(path, "")):
            found = probe.pressure("Linux")
        self.assertEqual(found["cpu"]["some"], {"avg10": 1.5, "avg60": 2.25, "avg300": 0.1})
        self.assertEqual(found["memory"]["full"]["avg60"], 0.3)
        self.assertNotIn("io", found)

    def stalled(self, **breakdown):
        return {"io": {"some": {"avg60": 70.0}, "full": {"avg60": 65.5}, **breakdown}}

    def test_a_background_copy_on_a_slow_disk_is_not_an_alert(self):
        alert = ["Disk I/O stalled tasks 66% of the last minute"]
        # Without the breakdown, and when nothing says a job is running, the stall is reported as before.
        self.assertEqual(pressure_issues(self.stalled()), alert)
        self.assertEqual(pressure_issues(self.stalled(waiting=[], background=[])), alert)
        mount = {"unit": "srv-archive.mount", "some": 34.3, "low_priority": False}
        self.assertEqual(pressure_issues(self.stalled(waiting=[mount], background=[])), alert)
        # A low-priority job is running and only the disk's own helper waits with it.
        copying = self.stalled(waiting=[mount], background=["nightly-archive.service"])
        self.assertEqual(pressure_issues(copying), [])
        self.assertEqual(io_background(copying), ["nightly-archive.service"])
        self.assertEqual(io_background_note(copying), "Only background work is waiting: nightly-archive")
        # The job itself waiting counts as a job even if it used no processor while the probe looked.
        waiting_job = self.stalled(waiting=[{"unit": "backup.service", "some": 60.0, "low_priority": True}], background=[])
        self.assertEqual(pressure_issues(waiting_job), [])
        # A session or an ordinary service held up beside the job is everybody's problem again.
        for unit in ("user-1000.slice", "smbd.service"):
            shared = self.stalled(waiting=[mount, {"unit": unit, "some": 22.0, "low_priority": False}],
                                  background=["nightly-archive.service"])
            self.assertEqual(pressure_issues(shared), alert)
            self.assertIsNone(io_background_note(shared))
        # Waiting a little is not being held up.
        slight = self.stalled(waiting=[mount, {"unit": "smbd.service", "some": 2.0, "low_priority": False}],
                              background=["a.service", "b.service", "c.service"])
        self.assertEqual(pressure_issues(slight), [])
        self.assertEqual(io_background_note(slight), "Only background work is waiting: a, b and others")
        # Memory and processor alerts are untouched.
        self.assertEqual(pressure_issues({**copying, "memory": {"full": {"avg60": 12.4}}}),
                         ["Memory is thrashing: tasks stalled 12% of the last minute"])

    def test_only_a_verified_dedicated_backup_share_counts(self):
        def status(*shares):
            return json.dumps({"tcons": {str(i): {"service": name} for i, name in enumerate(shares)}})

        with patch.object(probe, "command", return_value="no") as run:
            self.assertFalse(probe.only_time_machine_share("Archive"))
            self.assertEqual(run.call_count, 1)
        for raw, expected in [(status("Archive", "Archive"), True), (status("Archive", "Files"), False),
                              (status("Files"), False), (status(), False), ("", False), ("[]", False),
                              ('{"tcons":{"1":null}}', False), ('{"tcons":[]}', False)]:
            with self.subTest(raw=raw), patch.object(probe, "command", side_effect=["yes", raw]) as run:
                self.assertEqual(probe.only_time_machine_share("Archive"), expected)
                self.assertEqual(run.call_args.args[0], ["sudo", "-n", "/usr/bin/smbstatus", "--shares", "--json"])

    def test_time_machine_must_explain_the_stall_and_leave_other_work_unaffected(self):
        psi = "some avg10=45 avg60=45 avg300=42\nfull avg10=40 avg60=40 avg300=38\n"

        def sample(share, some, *others):
            smb = {"unit": "smb.service", "some": some, "low_priority": False}
            with patch.object(probe, "text", side_effect=lambda path: psi if path == "/proc/pressure/io" else ""), \
                    patch.object(probe, "io_waiting", return_value={"waiting": [smb, *others], "background": []}):
                return probe.pressure("Linux", share)

        warning = ["Disk I/O stalled tasks 40% of the last minute"]
        with patch.object(probe, "only_time_machine_share", return_value=True) as verify:
            self.assertEqual(pressure_issues(sample(None, 41)), warning)
            self.assertEqual(pressure_issues(sample("Archive", 12)), warning)
            verify.assert_not_called()
            backup = sample("Archive", 39)
            verify.assert_called_once_with("Archive")
            self.assertEqual(pressure_issues(backup), [])
            self.assertEqual(io_background(backup), ["Time Machine"])
            self.assertNotIn("Archive", json.dumps(backup))
            for other in ("user-1000.slice", "media.service"):
                shared = sample("Archive", 39, {"unit": other, "some": 10, "low_priority": False})
                self.assertEqual(pressure_issues(shared), warning)
            verify.return_value = False
            self.assertEqual(pressure_issues(sample("Archive", 40)), warning)

    def test_probe_says_who_waits_on_the_disk(self):
        def psi(some):
            return "some avg10=0.00 avg60=%.2f avg300=0.00 total=1\nfull avg10=0.00 avg60=%.2f avg300=0.00 total=1\n" % (some, some)

        with tempfile.TemporaryDirectory() as root:
            groups = {"system.slice/archive.service": (0.0, ["11", "12"]), "system.slice/srv-disk.mount": (34.31, ["20"]),
                      "system.slice/smbd.service": (0.01, ["30"]), "system.slice/idle-niced.service": (0.0, ["40"]),
                      "user.slice/user-1000.slice": (2.5, ["50"]), "init.scope": (0.0, ["1"])}
            for name, (some, pids) in groups.items():
                directory = Path(root, name)
                directory.mkdir(parents=True)
                (directory / "io.pressure").write_text(psi(some))
                (directory / "cgroup.procs").write_text("\n".join(pids) + "\n")
            nice = {"11": 19, "12": 19, "20": 0, "30": 0, "40": 19, "50": 0, "1": 0}
            real = probe.text

            def text(path):
                if path.startswith("/proc/"):
                    pid = path.split("/")[2]
                    return "%s (a b) c) S 1 %s" % (pid, " ".join(["0"] * 14 + [str(nice[pid])] + ["0"] * 20)) if pid in nice else ""
                return real(path)

            reads = {}

            def cpu(path):
                # Only the archive job uses the processor between the two readings.
                reads[path] = reads.get(path, 0) + 1
                return 1000 * reads[path] if path.endswith("archive.service") else 500

            with patch.object(probe, "text", side_effect=text), patch.object(probe, "cgroup_cpu", side_effect=cpu):
                found = probe.io_waiting(root, window=0)
                self.assertIsNone(probe.io_waiting(root + "/missing", window=0))
        self.assertEqual(found, {"waiting": [{"unit": "srv-disk.mount", "some": 34.31, "low_priority": False},
                                             {"unit": "user-1000.slice", "some": 2.5, "low_priority": False}],
                                 "background": ["archive.service"]})
        self.assertEqual(pressure_issues({"io": {"full": {"avg60": 58.0}, **found}}), [])

    def test_probe_looks_for_who_waits_only_under_pressure(self):
        files = {"/proc/pressure/io": "some avg10=1.00 avg60=3.00 avg300=1.00 total=5\nfull avg10=0.00 avg60=2.00 avg300=0.00 total=0\n"}
        with patch.object(probe, "text", side_effect=lambda path: files.get(path, "")), \
                patch.object(probe, "io_waiting", return_value={"waiting": [], "background": ["x.service"]}) as scan:
            self.assertNotIn("background", probe.pressure("Linux")["io"])
            scan.assert_not_called()
            files["/proc/pressure/io"] = files["/proc/pressure/io"].replace("avg60=2.00", "avg60=40.00")
            self.assertEqual(probe.pressure("Linux")["io"]["background"], ["x.service"])


class ProbeParsingTests(unittest.TestCase):
    def test_sunshine_log_last_event_wins(self):
        log = ("[2026-10-31 08:20:22.466]: Info: CLIENT CONNECTED\n"
               "[2026-10-31 08:24:23.590]: Info: CLIENT DISCONNECTED\n"
               "[2026-10-31 11:51:14.736]: Info: CLIENT CONNECTED\n")
        with patch.object(probe, "running_programs", return_value={"sunshine"}), \
                patch.object(probe, "log_tail", side_effect=lambda path, size=0: log if path.endswith("/.config/sunshine/sunshine.log") else ""):
            found = probe.sunshine_stream("Linux")
        self.assertTrue(found["streaming"])
        self.assertEqual(time.strftime("%H:%M", time.localtime(found["since"])), "11:51")
        with patch.object(probe, "running_programs", return_value=set()):
            self.assertIsNone(probe.sunshine_stream("Linux"))

    def test_who_keeps_only_remote_terminals(self):
        who = ("alex     tty1         2026-10-31 16:49\n"
               "alex     pts/0        2026-10-31 17:02 (192.0.2.15)\n"
               "alex     pts/1        2026-10-31 17:03 (:0)\n")
        with patch.object(probe, "command", return_value=who):
            self.assertEqual(probe.remote_terminals(), [{"user": "alex", "tty": "pts/0", "from": "192.0.2.15"}])

    def test_proc_net_tcp_address(self):
        self.assertEqual(probe.hex_address("0100007F:1F90"), "127.0.0.1")
        self.assertEqual(probe.hex_address("0000000000000000FFFF00000100007F:1F90"), "127.0.0.1")

    def test_coredumps_since_boot(self):
        rows = [{"time": 1_793_000_000_000_000, "pid": 1, "sig": 11, "exe": "/usr/bin/light-locker"}]
        with patch.object(probe, "command", return_value=json.dumps(rows)), \
                patch.object(probe.shutil, "which", return_value="/usr/bin/coredumpctl"), \
                patch.object(probe, "text", return_value="oom_kill 2\n"):
            found = probe.crashes("Linux", 1_792_000_000)
        self.assertEqual(found["oom_kills"], 2)
        self.assertEqual(found["items"], [{"at": 1_793_000_000.0, "name": "light-locker", "signal": 11}])

    def test_mac_diagnostics_are_not_crashes_even_for_the_same_program(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            reports = home / "Library/Logs/DiagnosticReports"
            reports.mkdir(parents=True)

            def write(name, payload, stamp="2026-01-01 02:00:00.00 +0200", kind="309"):
                header = {"app_name": "Example", "bug_type": kind, "timestamp": stamp}
                (reports / (name + ".ips")).write_text(json.dumps(header) + "\n" + json.dumps(payload))

            write("diagnostic", {"isSimulated": 1, "termination": {"indicator": "Application Triggered Fault"}})
            write("another", {"isNonFatal": True})
            write("legacy", {"isNonFatal": "true"}, kind=109)
            write("older", {}, "2025-12-31 23:59:59 +0000")
            write("actual", {"isSimulated": 0, "isNonFatal": "false", "exception": {"type": "EXC_CRASH"}})
            # Every file was just written, but the older incident predates this boot.
            for p in reports.iterdir():
                os.utime(p, (1767225800, 1767225800))
            scandir = os.scandir
            with patch.object(probe.Path, "home", return_value=home), \
                    patch.object(probe.os, "scandir", side_effect=lambda place: scandir(place) if place == reports else iter(())):
                found = probe.crashes("Darwin", 1767225600)
            self.assertEqual(found["count"], 1)
            self.assertEqual(found["items"], [{"name": "Example", "at": 1767225600, "signal": None}])

    def test_mac_crash_fallback_and_nested_fields(self):
        self.assertEqual(probe.mac_crash_time({"timestamp": "unknown"}, "legacy report", 42), 42)
        self.assertEqual(probe.mac_crash_time({}, '{"metadata":{"isSimulated":true}}', 42), 42)
        self.assertIsNone(probe.mac_crash_time({"isSimulated": True}, "", 42))

    def test_mac_kills_for_a_programs_own_limit_are_not_out_of_memory(self):
        def report(name, reason):
            return ('{"bug_type":"298","timestamp":"2026-11-23 01:43:55.00 +0200"}\n{\n  "processes" : [\n  {\n'
                    '    "name" : "Finder",\n    "rpages" : 900\n  },\n  {\n    "name" : "' + name + '",\n'
                    '    "reason" : "' + reason + '",\n    "rpages" : 1125\n  }\n]\n}\n')

        self.assertFalse(probe.jetsam_shortage(report("knowledgeconstructiond", "per-process-limit")))
        self.assertTrue(probe.jetsam_shortage(report("Brave Browser", "vm-pageshortage")))
        self.assertTrue(probe.jetsam_shortage('{\n  "processes" : [ ]\n}\n'))
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            reports = home / "Library/Logs/DiagnosticReports"
            reports.mkdir(parents=True)
            (reports / "JetsamEvent-2026-11-23-014355.ips").write_text(report("knowledgeconstructiond", "per-process-limit"))
            (reports / "JetsamEvent-2026-11-23-020000.ips").write_text(report("spotlightknowledged.updater", "highwater"))
            scandir = os.scandir
            with patch.object(probe.Path, "home", return_value=home), \
                    patch.object(probe.os, "scandir", side_effect=lambda place: scandir(place) if str(place).startswith(str(home)) else iter(())):
                self.assertEqual(probe.crashes("Darwin", 1)["oom_kills"], 0)
                (reports / "JetsamEvent-2026-11-23-030000.ips").write_text(report("Brave Browser", "vm-compressor-space-shortage"))
                self.assertEqual(probe.crashes("Darwin", 1)["oom_kills"], 1)


if __name__ == "__main__":
    unittest.main()
