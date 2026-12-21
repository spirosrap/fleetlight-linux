import json
import unittest
import urllib.error
import urllib.request
from unittest.mock import patch

from fleetlight import config, mobile_feed, software
from fleetlight.monitor import History, issues

NOW = 1_795_000_000.0


def fleet():
    return {"version": 1, "mobile_feed": True, "hosts": [
        {"id": "desk", "name": "Desk", "local": True, "services": ["tailscaled", "docker"], "optional_services": ["docker"]},
        {"id": "server", "name": "Server", "alias": "server", "feed_id": "server-restored", "services": ["smb"]},
        {"id": "studio", "name": "Studio", "alias": "studio"},
        {"id": "attic", "name": "Attic", "alias": "attic"}]}


def online(ident, **extra):
    return {"id": ident, "status": "online", "checked_at": NOW - 5, "os": "Linux", "distribution": "Omarchy 4.5.0",
            "package_manager": "omarchy", "uptime": 86400, "disk_percent": 29, "memory_percent": 47.4, "load": 1.5, "cpus": 8,
            "swap_total": 1000, "swap_used": 100, "cpu_temperature": 52.6, "battery": {"percent": 99, "state": "full"},
            "failed_units": [], "processes": {"cpu": [["chromium", 14]]}, "codex": "0.171.0", "claude": "2.1.330",
            "check_ms": 2228, "services": {}, **extra}


def history():
    store = History("/nonexistent/fleetlight-test/history.json")
    for step in range(100):
        moment = NOW - 86400 + step * 864
        for ident in ("desk", "server", "studio"):
            store.series.setdefault(ident, []).append([moment, 1, 29, 47, 12, 1.5, 52, 2000 + step])
    store.events = [
        {"time": NOW - 900, "host": "server", "message": "smb: failed; Memory usage is high"},
        {"time": NOW - 840, "host": "server", "message": "smb: failed; Memory usage is high"},
        {"time": NOW - 600, "host": "gone", "message": "SSH connection unavailable"},
        {"time": NOW - 300, "host": "server", "message": "Connection and services healthy"}]
    return store


class MobileFeedTests(unittest.TestCase):
    def build(self):
        snapshots = {
            "desk": online("desk", services={"tailscaled": "active", "docker": "inactive"}, optional_services=["docker"]),
            "server": online("server", services={"smb": "failed"}, memory_percent=97,
                             error="unused", os="Linux"),
            "studio": {"id": "studio", "status": "offline", "checked_at": NOW - 5,
                       "error": "SSH connection to 192.0.2.15 unavailable"}}
        checks = {
            "desk": {"system": {"state": "available", "detail": "2 package updates", "packages": ["linux", "flatpak:org.gnome.Platform"],
                                "checked_at": NOW - 60},
                     "restart": {"state": "available", "detail": "Restart required"},
                     "desktop": {"state": "available", "installed": "1.0", "latest": "1.1", "provider": "linux-pacman", "checked_at": NOW - 60}},
            "server": {"system": {"state": "current", "detail": "0 package updates", "packages": [], "checked_at": NOW - 60}}}
        last_seen = {"studio": {"status": "online", "os": "Linux", "package_manager": "apt"}}
        return mobile_feed.document(fleet(), snapshots, checks, history(), "0.9.0", now=NOW, refresh_ms=4100, last_seen=last_seen)

    def test_document_matches_the_schema_the_phone_reads(self):
        feed = self.build()
        self.assertEqual(feed["schemaVersion"], 1)
        self.assertEqual(feed["generatedAt"], "2026-11-18T11:06:40Z")
        self.assertEqual(feed["observer"], {"id": "desk", "name": "Desk", "appVersion": "v0.9.0 (Linux)", "status": "reporting",
                                            "lastRefreshDurationMilliseconds": 4100})
        self.assertEqual(feed["summary"], {"total": 4, "online": 2, "offline": 1, "accessIssues": 0, "slowConnections": 0,
                                           "alerts": 1, "updatesAvailable": 1, "restartRequired": 1})
        json.loads(mobile_feed.encode(feed))

    def test_healthy_computer_with_updates_waiting(self):
        desk = self.build()["hosts"][0]
        self.assertEqual((desk["id"], desk["state"], desk["status"], desk["issueTypes"]), ("desk", "online", "online", ["restart", "updates"]))
        self.assertEqual(desk["detail"], "Root disk 29% used")
        self.assertEqual((desk["platform"], desk["operatingSystem"], desk["health"]), ("Linux", "Omarchy 4.5.0", 100))
        self.assertEqual((desk["memoryPercent"], desk["swapPercent"], desk["cpuTemperatureCelsius"], desk["fullProbeMs"]), (47, 10, 53, 2228))
        self.assertEqual((desk["topProcess"], desk["fleetlightVersion"], desk["restartRequired"]), ("chromium 14%", "v0.9.0 (Linux)", True))
        self.assertEqual(desk["services"], [{"kind": "service", "name": "tailscaled", "state": "healthy", "detail": "Active"},
                                            {"kind": "service", "name": "docker", "state": "ok", "detail": "Not running (optional)"}])
        self.assertEqual((desk["codexDesktopAppState"], desk["codexDesktopAppUpdateAvailable"], desk["codexDesktopAppAvailableVersion"]),
                         ("update-available", True, "1.1"))

    def test_time_machine_stall_stays_visible_without_a_phone_alert(self):
        waiting = [{"unit": "smbd.service", "some": 43, "time_machine": True, "low_priority": False}]
        pressure = {"io": {"full": {"avg60": 41}, "some": {"avg60": 44}, "waiting": waiting}}
        data = online("server", pressure=pressure)

        def server():
            return mobile_feed.document(fleet(), {"server": data}, {}, history(), "0.17.1", now=NOW)["hosts"][1]

        host = server()
        self.assertEqual((host["state"], host["warnings"]), ("online", []))
        row = host["pressure"][0]
        self.assertEqual((row["percent"], row["level"]), (41, "ok"))
        self.assertIn("Time Machine", row["detail"])
        data["services"] = {"smb": "failed"}
        self.assertEqual(server()["state"], "attention")
        data["services"] = {}
        waiting.append({"unit": "user-1000.slice", "some": 22, "low_priority": False})
        self.assertEqual(server()["state"], "attention")
        self.assertEqual(server()["pressure"][0]["level"], "bad")

    def test_trouble_is_named_once(self):
        server = self.build()["hosts"][1]
        self.assertEqual((server["id"], server["state"], server["issueTypes"]), ("server-restored", "attention", ["alerts"]))
        self.assertEqual(server["detail"], "Memory usage is high; smb: failed")
        self.assertEqual(server["services"], [{"kind": "service", "name": "smb", "state": "failed", "detail": "Failed"}])
        # The stopped service is told by its own entry, so only the other finding is a warning.
        self.assertEqual(server["warnings"], [{"kind": "alert", "title": "Memory usage is high"}])
        self.assertEqual(server["health"], 80)
        self.assertNotIn("fleetlightVersion", server)

    @patch("fleetlight.monitor.time.time", lambda: NOW)
    def test_mac_app_crash_is_a_stability_event_not_a_live_phone_fault(self):
        crashed = NOW - 3600
        snapshot = online("studio", os="Darwin", distribution="15.0",
                          crashes={"items": [{"name": "Test Browser", "at": crashed}]})
        journal = [{"host": "studio", "kind": "crash", "time": crashed, "title": "Test Browser crashed"}]
        feed = mobile_feed.document(fleet(), {"studio": snapshot}, {}, history(), "v", now=NOW, journal=journal)
        host = next(item for item in feed["hosts"] if item["id"] == "studio")
        self.assertEqual((host["state"], host["status"], host["issueTypes"], host["warnings"]),
                         ("online", "online", [], []))
        self.assertEqual((host["detail"], host["health"], feed["summary"]["alerts"]), ("Root disk 29% used", 100, 0))
        self.assertTrue(host["stability"]["crashAlert"])
        self.assertEqual(host["stability"]["crashes"][0]["lastAt"], mobile_feed.iso(crashed))
        self.assertIn(("studio", "crashed"), [(event["hostId"], event["kind"]) for event in feed["incidents"]])
        self.assertTrue(issues(snapshot)[0].startswith("Test Browser crashed at "))

    @patch("fleetlight.monitor.time.time", lambda: NOW)
    def test_mac_crash_history_does_not_affect_other_alerts(self):
        snapshot = online("studio", os="Darwin", crashes={"items": [{"name": "Editor", "at": NOW - 1800}]})

        def entry(**changes):
            return mobile_feed.host_entry(fleet()["hosts"][2], {**snapshot, **changes}, {}, 1, "v", now=NOW)

        for changes, reason in [({"services": {"sync": "failed"}}, "sync: failed"),
                                ({"pressure": {"memory_level": "critical"}}, "Memory pressure is critical"),
                                ({"oom_events": [NOW - 60]}, "Out of memory")]:
            with self.subTest(reason=reason):
                host = entry(**changes)
                self.assertEqual((host["state"], host["issueTypes"], host["health"]), ("attention", ["alerts"], 90))
                self.assertIn(reason, host["detail"])
                self.assertNotIn("Editor", host["detail"])
        self.assertEqual(entry(os="Linux")["state"], "attention")
        self.assertEqual(entry(status="offline")["state"], "offline")
        self.assertFalse(entry(crashes_seen_until=NOW)["stability"]["crashAlert"])

    def test_unreachable_and_unchecked_computers(self):
        feed = self.build()
        studio, attic = feed["hosts"][2], feed["hosts"][3]
        self.assertEqual((studio["state"], studio["issueTypes"], studio["health"], studio["platform"]), ("offline", ["offline"], 0, "Linux"))
        self.assertEqual(studio["detail"], "SSH connection to [address] unavailable")
        self.assertEqual((attic["state"], attic["detail"], attic["issueTypes"]), ("unknown", "Not checked yet", []))
        self.assertNotIn("health", attic)
        # A Linux computer that is offline now keeps its package entry from the last time it was seen.
        self.assertEqual([item["hostId"] for item in feed["linuxUpdates"]], ["desk", "server-restored", "studio"])

    def test_linux_updates(self):
        desk, server, _ = self.build()["linuxUpdates"]
        self.assertEqual((desk["state"], desk["availableCount"], desk["flatpakCount"], desk["restartRequired"], desk["packageManager"]),
                         ("updateAvailable", 2, 1, True, "omarchy"))
        self.assertEqual((server["state"], server["availableCount"], server["restartRequired"]), ("current", 0, False))

    def test_incidents_fold_repeats_and_skip_removed_computers(self):
        found = self.build()["incidents"]
        self.assertEqual([(item["hostId"], item["kind"], item["severity"], item["title"], item["detail"]) for item in found],
                         [("server-restored", "recovered", "info", "Healthy again", ""),
                          ("server-restored", "attention", "warning", "smb: failed", "Memory usage is high")])
        self.assertEqual(found[1]["startedAt"], mobile_feed.iso(NOW - 900))

    def test_metrics_and_timing(self):
        feed = self.build()
        samples = [item for item in feed["metrics"] if item["hostId"] == "desk"]
        self.assertTrue(40 <= len(samples) <= 49)
        self.assertEqual({item["hostId"] for item in feed["metrics"]}, {"desk", "server-restored", "studio"})
        self.assertEqual((samples[-1]["state"], samples[-1]["diskPercent"], samples[-1]["memoryPercent"], samples[-1]["loadAverage"]),
                         ("online", 29, 47, 1.5))
        timing = [item for item in feed["timingComparisons"] if item["hostId"] == "server-restored"]
        self.assertEqual([item["windowHours"] for item in timing], [1, 6, 24])
        self.assertTrue(all(item["metric"] == "fullProbe" for item in timing))
        day = timing[-1]
        # The oldest sample sits exactly a day back, which belongs to the period before.
        self.assertEqual((day["currentSampleCount"], day["previousSampleCount"], day["previousAverageMs"]), (99, 1, 2000))
        self.assertIsNone(day["previousCoverageSeconds"])
        # The computer running Fleetlight has no connection to time.
        self.assertFalse([item for item in feed["timingComparisons"] if item["hostId"] == "desk"])

    def detailed(self):
        """A feed with everything the app's pages show: one busy computer, agents, a website, the Software table, a job."""
        desk = online(
            "desk", cpu_percent=41.6, kernel="7.3.6-11-omarchy", architecture="x86_64", memory_used=14 * 2**30, memory_total=30 * 2**30,
            disk_free=600 * 2**30, disk_total=1000 * 2**30, fan={"rpm": 2400}, network={"interface": "wlan0", "wireless": True},
            battery={"percent": 96, "state": "not charging", "temperature": 40.6}, agy="1.5.23", tailscale={"version": "1.98.2"},
            presence={"desktop": "Hyprland", "user": "someone", "locked": False, "idle_seconds": None, "displays_off": False,
                      "stream": {"streaming": False, "since": NOW - 7200}, "remote_desktop": [], "remote_sessions": [],
                      "terminals": [{"user": "someone", "tty": "pts/3", "from": "192.0.2.44"}]},
            pressure={"cpu": {"some": {"avg10": 1.0, "avg60": 2.5, "avg300": 3.0}},
                      "memory": {"some": {"avg10": 0.0, "avg60": 6.0, "avg300": 1.0}, "full": {"avg10": 0.0, "avg60": 5.5, "avg300": 0.5}}},
            disks=[{"mount": "/", "total": 1000 * 2**30, "free": 600 * 2**30, "percent": 40},
                   {"mount": "/run/media/someone/Backup", "total": 2000 * 2**30, "free": 100 * 2**30, "percent": 95}],
            memory_filesystems=[{"mount": "/tmp", "total": 2**34, "free": 2**32, "percent": 75},
                                {"mount": "/dev/shm", "total": 2**34, "free": 2**34, "percent": 0}],
            processes={"cpu": [["brave", 38.5, 12], ["python3", 4.0, 1]], "memory": [["brave", 3 * 2**30, 12]]},
            crashes={"since": NOW - 86400, "count": 3, "oom_kills": 1,
                     "items": [{"name": "agy", "at": NOW - 3600}, {"name": "agy", "at": NOW - 7200}, {"name": "adb", "at": NOW - 50000}]},
            oom_events=[NOW - 1800], journal_errors={"count": 500, "capped": True, "top": [["kernel", 320], ["sshd", 90]]},
            failed_units=["backup.service"], services={"tailscaled": "active", "docker": "inactive"}, optional_services=["docker"])
        checks = {"desk": {
            "system": {"state": "available", "detail": "2 package updates", "packages": ["linux", "chromium 131.0.6778.85-1"],
                       "held": [{"change": "python312 3.12.16-1 -> 3.12.16-2", "reason": "openssl-3 is not available in /home/user/.cache"}],
                       "checked_at": NOW - 60},
            "restart": {"state": "available", "detail": "Restart required: the kernel was updated"},
            "cli": {"state": "current", "installed": "0.171.0", "latest": "0.171.0", "provider": "mise"},
            "claude": {"state": "available", "installed": "2.1.330", "latest": "2.1.331", "provider": "native"},
            "agy": {"state": "unsupported", "installed": "1.5.23", "latest": "1.5.24", "provider": "native",
                    "detail": "This installation needs a manual update"}}}
        fleet_ = {**fleet(), "refresh_seconds": 60, "agents": {"codex": True, "cursor": False, "claude": True},
                  "sites": [{"id": "shop", "name": "Shop", "url": "https://shop.example.org/status.json"}]}
        fleet_["hosts"] = fleet_["hosts"][:1]
        table = software.matrix(fleet_["hosts"], {"desk": desk}, checks, {"desk": {"claude": NOW - 7 * 3600}}, now=NOW)
        agents = {"claude": {"id": "claude", "name": "Claude", "state": "ok", "plan": "Max 5x $100", "remaining_percent": 76,
                             "detail": "76% 5h · 4h 2m", "checked_at": NOW - 30, "renewal": {"at": NOW + 5 * 86400, "ends": False},
                             "windows": [{"label": "5h", "remaining_percent": 76, "reset_at": NOW + 14520, "reset": "4h 2m"},
                                         {"label": "weekly", "remaining_percent": 96.4, "reset_at": NOW + 400000}]},
                  "codex": {"id": "codex", "name": "Codex", "state": "error", "detail": "Sign in again as me@example.org",
                            "stale": "Token expired"},
                  "cursor": {"id": "cursor", "name": "Cursor", "state": "ok", "remaining_percent": 94, "windows": []}}
        sites = {"shop": {"id": "shop", "name": "Shop", "url": "https://shop.example.org/status.json", "state": "stale",
                          "generated_at": NOW - 9 * 3600, "product_count": 412, "checked_at": NOW - 20,
                          "collection_method": "firefox_fallback",
                          "issues": ["Shop last updated 9 hours ago (alert after 4 hours)"],
                          "detail": "Shop last updated 9 hours ago (alert after 4 hours)"}}
        installs = [{"kind": "claude", "title": "Claude CLI 2.1.330", "hosts": fleet_["hosts"], "at": NOW - 86400, "packages": 0}]
        jobs = [{"id": "j1", "host": fleet_["hosts"][0], "kind": "claude", "phase": "Installing 2.1.331 for /home/user", "started_at": NOW - 40}]
        return mobile_feed.document(fleet_, {"desk": desk}, checks, history(), "0.13.0", now=NOW, agents=agents, site_status=sites,
                                    table=table, installs=installs, jobs=jobs, automatic=True)

    def test_a_computer_carries_what_its_page_shows(self):
        desk = self.detailed()["hosts"][0]
        self.assertEqual((desk["cpuPercent"], desk["uptimeSeconds"], desk["kernel"], desk["architecture"]), (42, 86400, "7.3.6-11-omarchy", "x86_64"))
        self.assertEqual((desk["memoryUsedBytes"], desk["memoryTotalBytes"], desk["diskFreeBytes"]), (14 * 2**30, 30 * 2**30, 600 * 2**30))
        self.assertEqual((desk["batteryPercent"], desk["batteryState"], desk["batteryTemperatureCelsius"], desk["fan"]),
                         (96, "not charging", 41, "2400 rpm"))
        self.assertEqual((desk["networkInterface"], desk["networkWireless"], desk["failedUnits"]), ("wlan0", True, ["backup.service"]))
        self.assertEqual(len(desk["availability"]), 24)
        self.assertEqual(desk["availability"][-1], 1.0)
        self.assertEqual(desk["storage"], [
            {"mount": "/", "percent": 40, "freeBytes": 600 * 2**30, "totalBytes": 1000 * 2**30, "memory": False},
            {"mount": "/run/media/[user]/Backup", "percent": 95, "freeBytes": 100 * 2**30, "totalBytes": 2000 * 2**30, "memory": False},
            {"mount": "/tmp", "percent": 75, "freeBytes": 2**32, "totalBytes": 2**34, "memory": True}])
        self.assertEqual(desk["topCpu"], [{"name": "brave", "percent": 38.5, "count": 12}, {"name": "python3", "percent": 4.0, "count": 1}])
        self.assertEqual(desk["topMemory"], [{"name": "brave", "bytes": 3 * 2**30, "count": 12}])

    def test_activity_leaves_out_who_and_from_where(self):
        presence = self.detailed()["hosts"][0]["presence"]
        self.assertEqual((presence["summary"], presence["inUse"]), ("Desktop unlocked", True))
        self.assertEqual([(row["title"], row["detail"], row["active"]) for row in presence["rows"]],
                         [("Hyprland", "Unlocked", True), ("Sunshine stream", "No client · last stream ended " +
                           __import__("time").strftime("%a %H:%M", __import__("time").localtime(NOW - 7200)), False),
                          ("SSH terminal", "1 open", True)])
        self.assertNotIn("someone", json.dumps(presence))
        self.assertNotIn("192.0.2", json.dumps(presence))
        away = {"desktop": None, "terminals": [{"user": "someone", "tty": "pts/0", "from": "192.0.2.9"}]}
        self.assertEqual(mobile_feed.presence({"presence": away}, NOW)["summary"], "SSH terminal")

    def test_pressure_and_stability(self):
        desk = self.detailed()["hosts"][0]
        cpu, memory = desk["pressure"]
        self.assertEqual((cpu["name"], cpu["percent"], cpu["level"]), ("CPU", 2.5, "ok"))
        self.assertEqual((memory["name"], memory["percent"], memory["level"]), ("Memory", 5.5, "warning"))
        self.assertIn("all stalled 5.5% over 1 min", memory["detail"])
        self.assertEqual(mobile_feed.pressure({"pressure": {"memory_level": "critical"}}),
                         [{"name": "Memory pressure", "detail": "Critical", "level": "bad"}])
        stalled = {"io": {"some": {"avg10": 77.4, "avg60": 70.0, "avg300": 64.4}, "full": {"avg60": 65.5}}}
        self.assertEqual(mobile_feed.pressure({"pressure": stalled})[0]["level"], "bad")
        stalled["io"].update(waiting=[{"unit": "srv-archive.mount", "some": 34.3, "low_priority": False}],
                             background=["nightly-archive.service"])
        row = mobile_feed.pressure({"pressure": stalled})[0]
        self.assertEqual((row["level"], row["percent"]), ("ok", 65.5))
        self.assertTrue(row["detail"].endswith("all stalled 65.5% over 1 min · only background work is waiting: nightly-archive"))
        found = desk["stability"]
        self.assertEqual((found["crashCount"], found["crashAlert"], found["oomKills"], found["oomLastAt"]),
                         (3, True, 1, mobile_feed.iso(NOW - 1800)))
        self.assertEqual(found["crashes"], [{"name": "agy", "count": 2, "lastAt": mobile_feed.iso(NOW - 3600)},
                                            {"name": "adb", "count": 1, "lastAt": mobile_feed.iso(NOW - 50000)}])
        self.assertEqual((found["loggedErrors"], found["loggedErrorsCapped"], found["loggedErrorSources"]), (500, True, "kernel 320, sshd 90"))
        dismissed = mobile_feed.stability({"crashes": {"since": NOW - 86400, "items": [{"name": "agy", "at": NOW - 3600}]},
                                           "crashes_seen_until": NOW - 60}, NOW)
        self.assertEqual((dismissed["crashAlert"], dismissed["crashesDismissedAt"]), (False, mobile_feed.iso(NOW - 60)))

    def test_applications_follow_the_software_table(self):
        found = {item["kind"]: item for item in self.detailed()["hosts"][0]["applications"]}
        self.assertEqual(list(found), ["cli", "claude", "agy", "tailscale"])
        self.assertEqual((found["cli"]["name"], found["cli"]["installed"], found["cli"]["tone"], found["cli"]["detail"]),
                         ("Codex CLI", "0.171.0", "current", "Up to date · mise"))
        # Behind for seven hours with automatic updates on: nothing is going to install it.
        self.assertEqual((found["claude"]["tone"], found["claude"]["latest"], found["claude"]["since"]),
                         ("stuck", "2.1.331", mobile_feed.iso(NOW - 7 * 3600)))
        self.assertEqual((found["agy"]["tone"], found["tailscale"]["installed"]), ("stuck", "1.98.2"))

    def test_every_computer_carries_its_system_and_what_waits_for_it(self):
        desk = self.detailed()["hosts"][0]
        self.assertEqual(desk["systemUpdate"], {
            "release": "Omarchy 4.5.0", "state": "available", "automatic": True, "installer": "Fleetlight", "count": 2,
            "restartRequired": True, "summary": "2 updates ready", "detail": "2 package updates",
            "checkedAt": mobile_feed.iso(NOW - 60)})
        host = {"id": "mac", "name": "Mac", "alias": "mac"}
        mac = online("mac", os="Darwin", distribution="27.3", package_manager=None)
        offered = {"state": "available", "latest": "27.3.1", "restart": True, "automatic": False, "detail": "macOS Tahoe 27.3.1, Safari",
                   "items": [{"title": "macOS Tahoe 27.3.1", "version": "27.3.1", "restart": True}, {"title": "Safari", "version": "19.3"}],
                   "checked_at": NOW - 120}

        def entry(reading):
            checks = {"macos": reading}
            table = software.matrix([host], {"mac": mac}, {"mac": checks}, now=NOW)
            return mobile_feed.host_entry(host, mac, checks, 1, "v", cells=table["rows"][0]["cells"], now=NOW)["systemUpdate"]
        self.assertEqual(entry(offered), {
            "release": "macOS 27.3", "state": "available", "automatic": False, "count": 2, "newRelease": "macOS 27.3.1",
            "items": ["macOS Tahoe 27.3.1", "Safari"], "restartRequired": True,
            "summary": "macOS 27.3.1 · install it in Software Update",
            "detail": "macOS Tahoe 27.3.1, Safari · restarts the Mac · Install it from Software Update on the Mac",
            "checkedAt": mobile_feed.iso(NOW - 120)})
        automatic = entry({**offered, "automatic": True})
        self.assertEqual((automatic["automatic"], automatic["installer"], automatic["summary"]),
                         (True, "macOS", "macOS 27.3.1 · macOS installs it"))
        self.assertEqual(entry({"state": "current", "items": [], "checked_at": NOW - 5}),
                         {"release": "macOS 27.3", "state": "current", "summary": "Up to date",
                          "detail": "macOS 27.3 · Software Update has nothing to install", "checkedAt": mobile_feed.iso(NOW - 5)})
        self.assertEqual(entry(None)["state"], "unknown")

    def test_linux_update_names_its_packages(self):
        update = self.detailed()["linuxUpdates"][0]
        self.assertEqual(update["packages"], ["linux", "chromium 131.0.6778.85-1"])
        self.assertEqual(update["held"], [{"change": "python312 3.12.16-1 → 3.12.16-2",
                                           "reason": "openssl-3 is not available in /home/[user]/.cache"}])
        self.assertEqual(update["restartDetail"], "Restart required: the kernel was updated")
        self.assertNotIn("packages", self.build()["linuxUpdates"][1])

    def test_agents_websites_software_and_jobs(self):
        feed = self.detailed()
        claude, codex = feed["agents"]
        self.assertEqual((claude["id"], claude["plan"], claude["remainingPercent"], claude["renewalAt"], claude["renewalEnds"]),
                         ("claude", "Max 5x $100", 76, mobile_feed.iso(NOW + 5 * 86400), False))
        self.assertEqual(claude["windows"], [{"label": "5h", "remainingPercent": 76, "resetAt": mobile_feed.iso(NOW + 14520)},
                                             {"label": "weekly", "remainingPercent": 96, "resetAt": mobile_feed.iso(NOW + 400000)}])
        self.assertNotIn("detail", claude)
        self.assertEqual((codex["state"], codex["detail"], codex["stale"], codex["windows"]),
                         ("error", "Sign in again as [account]", "Token expired", []))
        self.assertEqual(feed["sites"], [{"id": "shop", "name": "Shop", "state": "stale",
                                          "detail": "Shop last updated 9 hours ago (alert after 4 hours)",
                                          "issues": ["Shop last updated 9 hours ago (alert after 4 hours)"],
                                          "checkedAt": mobile_feed.iso(NOW - 20), "generatedAt": mobile_feed.iso(NOW - 9 * 3600),
                                          "productCount": 412, "collectionMethod": "firefox_fallback"}])
        found = feed["software"]
        self.assertEqual((found["headline"], found["tone"], found["counts"]["stuck"]), ("2 updates are not happening", "attention", 2))
        self.assertEqual([(item["name"], item["latest"], item["hosts"]) for item in found["stuck"]],
                         [("Claude CLI", "2.1.331", ["Desk"]), ("Antigravity CLI", "1.5.24", ["Desk"])])
        self.assertEqual([(item["name"], item["hosts"]) for item in found["ready"]], [("Linux packages", ["Desk"])])
        self.assertEqual(found["recent"], [{"title": "Claude CLI 2.1.330", "hosts": ["Desk"], "at": mobile_feed.iso(NOW - 86400)}])
        self.assertEqual(feed["jobs"], [{"hostId": "desk", "hostName": "Desk", "kind": "claude", "name": "Claude CLI",
                                         "phase": "Installing 2.1.331 for /home/[user]", "startedAt": mobile_feed.iso(NOW - 40)}])
        self.assertEqual((feed["automaticUpdates"], feed["checkIntervalSeconds"]), (True, 60))
        self.assertNotIn("example.org", mobile_feed.encode(feed).decode())

    def test_an_older_caller_gets_the_first_feed(self):
        feed = self.build()
        for key in ("agents", "sites", "software", "jobs", "automaticUpdates"):
            self.assertNotIn(key, feed)
        self.assertNotIn("applications", feed["hosts"][0])
        self.assertNotIn("cpuPercent", feed["hosts"][2])

    def test_redaction(self):
        self.assertEqual(mobile_feed.redact("fetch https://example.org/x from 192.0.2.7 as me@example.org in /home/user/src"),
                         "fetch [url] from [address] as [account] in /home/[user]/src")

    def test_configuration(self):
        self.assertTrue(config.mobile_feed_enabled(config.validate(fleet())))
        self.assertFalse(config.mobile_feed_enabled({"version": 1}))
        with self.assertRaises(ValueError):
            config.validate({**fleet(), "mobile_feed": "yes"})
        broken = fleet()
        broken["hosts"][1]["feed_id"] = "has space"
        with self.assertRaises(ValueError):
            config.validate(broken)


class FeedServerTests(unittest.TestCase):
    def fetch(self, port, path, method="GET"):
        request = urllib.request.Request(f"http://127.0.0.1:{port}{path}", method=method)
        try:
            with urllib.request.urlopen(request, timeout=3) as response:
                return response.status, response.read(), response.headers.get("Cache-Control")
        except urllib.error.HTTPError as error:
            error.close()
            return error.code, b"", None

    def test_serves_only_the_feed_and_only_once_published(self):
        server = mobile_feed.FeedServer()
        self.assertTrue(server.start(port=0))
        self.addCleanup(server.stop)
        port = server.server.server_address[1]
        self.assertEqual(server.server.server_address[0], "127.0.0.1")
        self.assertEqual(self.fetch(port, "/fleetlight/mobile-feed.json")[0], 503)
        server.publish(b'{"schemaVersion":1}')
        self.assertEqual(self.fetch(port, "/fleetlight/mobile-feed.json"), (200, b'{"schemaVersion":1}', "no-store"))
        self.assertEqual(self.fetch(port, "/mobile-feed.json?x=1")[:2], (200, b'{"schemaVersion":1}'))
        self.assertEqual(self.fetch(port, "/fleetlight/mobile-feed.json", "HEAD")[:2], (200, b""))
        self.assertEqual(self.fetch(port, "/fleet.json")[0], 404)
        self.assertEqual(self.fetch(port, "/")[0], 404)
        self.assertTrue(server.start(port=0))

    def test_reports_a_port_that_is_taken(self):
        first, second = mobile_feed.FeedServer(), mobile_feed.FeedServer()
        self.assertTrue(first.start(port=0))
        self.addCleanup(first.stop)
        self.assertFalse(second.start(port=first.server.server_address[1]))
        self.assertFalse(second.running)


if __name__ == "__main__":
    unittest.main()
