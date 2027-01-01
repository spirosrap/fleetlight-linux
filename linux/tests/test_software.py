import tempfile
import unittest
from pathlib import Path

from fleetlight import software, updates
from fleetlight.monitor import issues

HOUR = 3600
ONLINE = {"status": "online", "os": "Linux"}


def plan(state, installed="1.2.2", latest="1.2.3", provider="mise", **extra):
    return {"state": state, "installed": installed, "latest": latest, "provider": provider, "detail": "", **extra}


class CellTests(unittest.TestCase):
    def test_the_newest_release_is_current(self):
        found = software.cell("claude", ONLINE, {"claude": plan("current", "1.2.3")})
        self.assertEqual((found["tone"], found["text"]), ("current", "1.2.3"))

    def test_a_release_fleetlight_can_install_is_on_the_way(self):
        found = software.cell("claude", ONLINE, {"claude": plan("available")})
        self.assertEqual(found["tone"], "ready")
        self.assertIn("1.2.3 is released", found["detail"])
        self.assertIn("installs automatically", found["detail"])
        self.assertIn("ready to install", software.cell("claude", ONLINE, {"claude": plan("available")}, automatic=False)["detail"])

    def test_an_installation_fleetlight_cannot_update_is_stuck_at_once(self):
        found = software.cell("claude", ONLINE, {"claude": plan("unsupported", detail="This installation method requires a manual update")})
        self.assertEqual(found["tone"], "stuck")
        self.assertEqual(found["reason"], "This installation method requires a manual update")
        protected = software.cell("desktop", ONLINE, {"desktop": plan("protected", detail="This account cannot replace /Applications/ChatGPT.app")})
        self.assertEqual(protected["tone"], "stuck")
        # Nothing newer to install: being protected is not a problem yet.
        settled = software.cell("desktop", ONLINE, {"desktop": plan("protected", "1.2.3", detail="This account cannot replace /Applications/ChatGPT.app")})
        self.assertEqual(settled["tone"], "current")

    def test_an_application_that_cannot_run_the_release_here_is_not_called_stuck(self):
        found = software.cell("desktop", ONLINE, {"desktop": plan("unsupported", detail="The current macOS app requires Apple Silicon")})
        self.assertEqual(found["tone"], "waiting")

    def test_a_release_left_waiting_for_six_hours_is_stuck(self):
        plans = {"claude": plan("available")}
        now = 1_000_000
        self.assertEqual(software.cell("claude", ONLINE, plans, since=now - 5 * HOUR, now=now)["tone"], "ready")
        late = software.cell("claude", ONLINE, plans, since=now - 7 * HOUR, now=now)
        self.assertEqual(late["tone"], "stuck")
        self.assertEqual(late["reason"], "Automatic updates have not installed it")
        self.assertIn("behind for 7 hours", late["detail"])
        # With automatic updates off, waiting is the owner's choice.
        self.assertEqual(software.cell("claude", ONLINE, plans, since=now - 70 * HOUR, now=now, automatic=False)["tone"], "ready")
        failed = software.cell("claude", ONLINE, plans, since=now - 7 * HOUR, now=now,
                               last_job={"kind": "claude", "state": "failed", "phase": "The active version did not match"})
        self.assertEqual(failed["reason"], "The last update failed: The active version did not match")
        other = software.cell("claude", ONLINE, plans, since=now - 7 * HOUR, now=now, last_job={"kind": "cli", "state": "failed", "phase": "x"})
        self.assertEqual(other["reason"], "Automatic updates have not installed it")

    def test_a_packaged_program_waits_for_the_distribution_until_its_package_is_pending(self):
        plans = {"grok": plan("packaged", "1.0.100", "1.0.101", "pacman"), "system": {"state": "current", "packages": []}}
        found = software.cell("grok", ONLINE, plans)
        self.assertEqual(found["tone"], "waiting")
        self.assertIn("this computer's packages still offer 1.0.100", found["detail"])
        plans["system"] = {"state": "available", "packages": ["linux", "grok-cli"]}
        self.assertEqual(software.cell("grok", ONLINE, plans)["tone"], "ready")
        self.assertIn("comes with the next Linux package update", software.cell("grok", ONLINE, plans)["detail"])
        # A package that waits for the distribution is never stuck, however long it takes.
        plans["system"] = {"state": "current", "packages": []}
        self.assertEqual(software.cell("grok", ONLINE, plans, since=1, now=10_000_000)["tone"], "waiting")

    def test_tailscale_from_the_app_store_follows_the_store(self):
        behind = plan("packaged", "1.104.7", "1.106.3", "app-store", candidate="1.104.7")
        found = software.cell("tailscale", {"status": "online", "os": "Darwin"}, {"tailscale": behind})
        self.assertEqual(found["tone"], "waiting")
        self.assertIn("the App Store still offers 1.104.7", found["detail"])
        offered = dict(behind, candidate="1.106.3")
        self.assertEqual(software.cell("tailscale", {"status": "online", "os": "Darwin"}, {"tailscale": offered})["tone"], "ready")

    def test_absent_offline_and_unchecked(self):
        self.assertEqual(software.cell("agy", ONLINE, {"agy": plan("missing", None, detail="Antigravity CLI cannot run on this computer's processor")})["tone"], "absent")
        away = software.cell("claude", {"status": "offline", "claude": "1.2.2"}, {"claude": plan("offline")})
        self.assertEqual((away["tone"], away["text"]), ("offline", "1.2.2"))
        unchecked = software.cell("claude", {"status": "online", "claude": "1.2.2"}, {})
        self.assertEqual((unchecked["tone"], unchecked["text"]), ("unknown", "1.2.2"))
        self.assertEqual(software.cell("claude", ONLINE, {})["text"], "…")

    def test_the_system_column(self):
        self.assertEqual(software.cell("system", {"status": "online", "os": "Darwin"}, {})["tone"], "unknown")
        waiting = software.cell("system", ONLINE, {"system": {"state": "available", "packages": ["a", "b", "c"], "detail": "3 package updates"}})
        self.assertEqual((waiting["tone"], waiting["text"]), ("ready", "3 updates"))
        self.assertEqual(software.cell("system", ONLINE, {"system": {"state": "current"}, "restart": {"state": "available", "detail": "Kernel updated"}})["text"], "Restart")
        self.assertEqual(software.cell("system", ONLINE, {"system": {"state": "current"}, "restart": {"state": "current"}})["tone"], "current")


    def test_the_system_column_names_the_release(self):
        omarchy = {**ONLINE, "distribution": "Omarchy 4.6.1", "package_manager": "omarchy"}
        current = software.cell("system", omarchy, {"system": {"state": "current"}, "restart": {"state": "current"}})
        self.assertEqual((current["installed"], current["detail"]), ("Omarchy 4.6.1", "Omarchy 4.6.1 · Linux packages are up to date"))
        upgrade = software.cell("system", omarchy, {"system": {"state": "available", "packages": ["omarchy", "mesa"], "detail": "2 package updates",
                                                               "changes": ["omarchy 4.6.1-1 -> 4.7.0-1", "mesa 1 -> 2"]}})
        self.assertEqual((upgrade["tone"], upgrade["text"], upgrade["latest"]), ("ready", "2 updates", "4.7.0"))
        self.assertTrue(upgrade["detail"].startswith("Omarchy 4.7.0 · "))
        mint = {**ONLINE, "distribution": "Linux Mint 22.3", "package_manager": "apt"}
        packages = software.cell("system", mint, {"system": {"state": "available", "packages": ["base-files"], "changes": ["base-files 1 → 2"]}})
        self.assertIsNone(packages["latest"])
        self.assertEqual(software.cell("system", {"status": "offline", "os": "Linux", "distribution": "Linux Mint 22.3"}, {})["detail"],
                         "Computer is offline · last seen with Linux Mint 22.3")

    def test_a_mac_system_is_its_software_update(self):
        mac = {"status": "online", "os": "Darwin", "distribution": "27.3"}
        current = software.cell("system", mac, {"macos": {"state": "current", "checked_at": 1}})
        self.assertEqual((current["tone"], current["text"], current["installed"], current["name"]), ("current", "Current", "macOS 27.3", "macOS"))
        offered = {"state": "available", "latest": "27.3.1", "restart": True, "detail": "macOS Tahoe 27.3.1",
                   "items": [{"title": "macOS Tahoe 27.3.1", "version": "27.3.1", "restart": True}]}
        automatic = software.cell("system", mac, {"macos": {**offered, "automatic": True}})
        self.assertEqual((automatic["tone"], automatic["text"], automatic["latest"]), ("ready", "macOS 27.3.1", "27.3.1"))
        self.assertIn("macOS installs it automatically", automatic["detail"])
        manual = software.cell("system", mac, {"macos": {**offered, "automatic": False}})
        self.assertEqual((manual["tone"], manual["reason"]), ("stuck", "Install it from Software Update on the Mac"))
        safari = software.cell("system", mac, {"macos": {"state": "available", "automatic": False, "detail": "Safari",
                                                         "items": [{"title": "Safari", "version": "19.3"}]}})
        self.assertEqual((safari["text"], safari["latest"]), ("1 update", None))
        failed = software.cell("system", mac, {"macos": {"state": "unknown", "detail": "Software Update did not answer in time"}})
        self.assertEqual((failed["tone"], failed["detail"]), ("unknown", "Software Update did not answer in time"))
        self.assertEqual(software.cell("system", {**mac, "status": "offline"}, {})["tone"], "offline")

    def test_release_names(self):
        self.assertEqual(software.release_name({"os": "Darwin", "distribution": "27.3"}), "macOS 27.3")
        self.assertEqual(software.release_name({"os": "Darwin", "distribution": "macOS 27.3"}), "macOS 27.3")
        self.assertEqual(software.release_name({"os": "Linux", "distribution": "Omarchy 4.6.1"}), "Omarchy 4.6.1")
        self.assertEqual(software.release_name({"os": "Linux"}), "Linux")
        self.assertIsNone(software.release_name({}))


class MatrixTests(unittest.TestCase):
    HOSTS = [{"id": "a", "name": "Alpha"}, {"id": "b", "name": "Beta"}, {"id": "c", "name": "Gamma"}]

    def test_system_groups_keep_macs_and_linux_apart(self):
        snapshots = {"a": {"status": "online", "os": "Darwin", "distribution": "27.3"},
                     "b": {"status": "online", "os": "Linux", "distribution": "Omarchy 4.6.1"}}
        checks = {"a": {"macos": {"state": "available", "latest": "27.3.1", "automatic": False, "detail": "macOS Tahoe 27.3.1",
                                  "items": [{"title": "macOS Tahoe 27.3.1", "version": "27.3.1"}]}},
                  "b": {"system": {"state": "protected", "detail": "Linux packages cannot be updated"}}}
        table = software.matrix(self.HOSTS[:2], snapshots, checks)
        system = next(column for column in table["columns"] if column["kind"] == "system")
        self.assertIsNone(system["latest"])
        stuck = software.groups(table, "stuck")
        self.assertEqual(sorted((group["name"], group["latest"]) for group in stuck),
                         [("Linux packages", None), ("macOS", "27.3.1")])

    def table(self, **options):
        snapshots = {"a": ONLINE, "b": ONLINE, "c": {"status": "offline"}}
        checks = {"a": {"claude": plan("current", "1.2.3"), "cli": plan("current", "2.0.0", "2.0.0"),
                        "system": {"state": "current"}, "restart": {"state": "current"}},
                  "b": {"claude": plan("unsupported", detail="Needs a manual update"), "cli": plan("available", "1.9.0", "2.0.0"),
                        "system": {"state": "current"}, "restart": {"state": "current"}},
                  "c": {"claude": plan("offline"), "cli": plan("offline", "1.9.0", "2.0.0")}}
        return software.matrix(self.HOSTS, snapshots, checks, **options)

    def test_columns_nobody_has_are_left_out(self):
        table = self.table()
        self.assertEqual([column["kind"] for column in table["columns"]], ["cli", "claude", "system"])
        self.assertEqual(table["columns"][0]["latest"], "2.0.0")

    def test_counts_and_headline(self):
        table = self.table()
        self.assertEqual(table["counts"], {"current": 4, "ready": 1, "waiting": 0, "stuck": 1})
        self.assertEqual((table["settled"], table["online"]), (1, 2))
        self.assertEqual(software.headline(table), ("1 update is not happening", "attention"))
        self.assertEqual(software.summary(table), "1 not updating · 1 on the way")

    def test_groups_gather_computers_by_program_and_reason(self):
        table = self.table()
        stuck = software.groups(table, "stuck")
        self.assertEqual([(item["name"], [host["name"] for host in item["hosts"]], item["reason"]) for item in stuck],
                         [("Claude CLI", ["Beta"], "Needs a manual update")])
        ready = software.groups(table, "ready")
        self.assertEqual([(item["name"], item["installed"], item["latest"]) for item in ready], [("Codex CLI", ["1.9.0"], "2.0.0")])

    def test_everything_current(self):
        checks = {"a": {"claude": plan("current", "1.2.3"), "system": {"state": "current"}}}
        table = software.matrix(self.HOSTS[:1], {"a": ONLINE}, checks)
        self.assertEqual(software.headline(table), ("Everything is up to date", None))
        self.assertEqual(software.summary(table), "All up to date")


class RecentInstallTests(unittest.TestCase):
    HOSTS = [{"id": "a", "name": "Alpha"}, {"id": "b", "name": "Beta"}]

    def test_one_entry_per_release_with_the_computers_that_took_it(self):
        day = 1_800_000_000
        histories = {
            "a": [{"kind": "claude", "state": "succeeded", "finished_at": day + 60, "changes": ["Claude CLI 1.2.2 → 1.2.3"]},
                  {"kind": "claude", "state": "failed", "finished_at": day + 30, "changes": []},
                  {"kind": "system", "state": "succeeded", "finished_at": day + 10, "changes": ["linux 1 -> 2", "mesa 3 -> 4"]}],
            "b": [{"kind": "claude", "state": "succeeded", "finished_at": day + 90, "changes": ["Claude CLI 1.2.2 → 1.2.3"]},
                  {"kind": "system", "state": "succeeded", "finished_at": day + 20, "changes": ["curl 1 -> 2"]},
                  {"kind": "cli", "state": "succeeded", "finished_at": day - 86400 * 3, "changes": ["Codex CLI 1.9.0 → 2.0.0"]}]}
        found = software.recent_installs(self.HOSTS, histories)
        self.assertEqual([(item["title"], [host["name"] for host in item["hosts"]]) for item in found],
                         [("Claude CLI 1.2.2 → 1.2.3", ["Alpha", "Beta"]), ("Linux packages", ["Alpha", "Beta"]),
                          ("Codex CLI 1.9.0 → 2.0.0", ["Beta"])])
        self.assertEqual((found[0]["at"], found[1]["packages"]), (day + 90, 2))
        self.assertEqual(software.recent_installs(self.HOSTS, {}), [])
        self.assertEqual(len(software.recent_installs(self.HOSTS, histories, limit=1)), 1)


class BehindWatchTests(unittest.TestCase):
    HOSTS = [{"id": "a", "name": "Alpha"}]

    def test_the_clock_runs_only_while_a_computer_is_behind_and_answering(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "behind.json"
            watch = software.BehindWatch(path)
            behind = {"a": {"claude": plan("available")}}
            watch.observe(self.HOSTS, {"a": ONLINE}, behind, now=1000)
            watch.observe(self.HOSTS, {"a": ONLINE}, behind, now=5000)
            self.assertEqual(watch.since, {"a": {"claude": 1000}})
            # Kept across restarts of Fleetlight.
            self.assertEqual(software.BehindWatch(path).since, {"a": {"claude": 1000.0}})
            # Before the first check of a session nothing is known, so nothing is forgotten.
            watch.observe(self.HOSTS, {}, behind, now=5500)
            self.assertEqual(watch.since, {"a": {"claude": 1000}})
            watch.observe(self.HOSTS, {"a": {"status": "offline"}}, behind, now=6000)
            self.assertEqual(watch.since, {})
            watch.observe(self.HOSTS, {"a": ONLINE}, behind, now=7000)
            self.assertEqual(watch.since, {"a": {"claude": 7000}})
            watch.observe(self.HOSTS, {"a": ONLINE}, {"a": {"claude": plan("current", "1.2.3")}}, now=8000)
            self.assertEqual(watch.since, {})
            self.assertEqual(software.BehindWatch(path).since, {})

    def test_waiting_for_the_distribution_does_not_start_the_clock(self):
        watch = software.BehindWatch(persist=False)
        checks = {"a": {"grok": plan("packaged", "1.0.100", "1.0.101", "pacman"), "system": {"state": "current", "packages": []}}}
        watch.observe(self.HOSTS, {"a": ONLINE}, checks, now=1000)
        self.assertEqual(watch.since, {})

    def test_a_stuck_update_is_announced_in_words_that_do_not_change(self):
        plans = {"claude": plan("available")}
        early = software.stuck_updates(ONLINE, plans, {"claude": 1000}, now=1000 + 7 * HOUR)
        late = software.stuck_updates(ONLINE, plans, {"claude": 1000}, now=1000 + 40 * HOUR)
        self.assertEqual(early, late)
        self.assertEqual(issues({"status": "online", "stuck_updates": early}),
                         ["Claude CLI is not updating: Automatic updates have not installed it"])
        self.assertEqual(software.stuck_updates(ONLINE, plans, {"claude": 1000}, now=1000 + HOUR), [])


class TailscalePlanTests(unittest.TestCase):
    OFFICIAL = {"tailscale": {"version": "1.106.3", "app_store": "1.104.7"}}

    def snapshot(self, version, method, system="Linux"):
        return {"status": "online", "os": system, "tailscale": {"version": version, "method": method}}

    def test_current_packaged_and_store(self):
        self.assertEqual(updates.tailscale_plan(self.snapshot("1.106.3", "apt"), self.OFFICIAL)["state"], "current")
        packaged = updates.tailscale_plan(self.snapshot("1.104.7", "pacman"), self.OFFICIAL)
        self.assertEqual((packaged["state"], packaged["latest"]), ("packaged", "1.106.3"))
        store = updates.tailscale_plan(self.snapshot("1.104.7", "app-store", "Darwin"), self.OFFICIAL)
        self.assertEqual((store["state"], store["candidate"]), ("packaged", "1.104.7"))
        own = updates.tailscale_plan(self.snapshot("1.104.7", "standalone"), self.OFFICIAL)
        self.assertEqual(own["state"], "waiting")

    def test_a_package_repository_that_has_not_caught_up(self):
        snapshot = self.snapshot("1.104.7", "pacman")
        snapshot["package_manager"] = "omarchy"
        snapshot["tailscale"]["candidate"] = "1.104.7"
        behind = updates.tailscale_plan(snapshot, self.OFFICIAL)
        self.assertEqual((behind["state"], behind["candidate"]), ("packaged", "1.104.7"))
        self.assertEqual(behind["detail"], "1.106.3 is released · Omarchy's packages still offer 1.104.7")
        found = software.cell("tailscale", snapshot, {"tailscale": behind, "system": {"state": "current", "packages": []}})
        self.assertEqual((found["tone"], found["detail"]), ("waiting", "1.106.3 is released · Omarchy's packages still offer 1.104.7"))
        # Once the repository has it, the next package update brings it, even before the update check lists it.
        snapshot["tailscale"]["candidate"] = "1.106.3"
        ready = updates.tailscale_plan(snapshot, self.OFFICIAL)
        self.assertEqual(ready["detail"], "Update available · installs with Linux packages")
        found = software.cell("tailscale", snapshot, {"tailscale": ready, "system": {"state": "current", "packages": []}})
        self.assertEqual(found["tone"], "ready")
        # A probe that did not read the repository keeps the old wording.
        del snapshot["tailscale"]["candidate"]
        apt = dict(snapshot, package_manager="apt")
        found = software.cell("tailscale", apt, {"tailscale": updates.tailscale_plan(apt, self.OFFICIAL)})
        self.assertEqual(found["detail"], "1.106.3 is released · this computer's packages still offer 1.104.7")

    def test_an_update_made_after_the_release_check(self):
        snapshot = self.snapshot("1.104.7", "pacman")
        stale = updates.tailscale_plan(snapshot, self.OFFICIAL)
        snapshot["tailscale"]["version"] = "1.106.3"
        found = software.cell("tailscale", snapshot, {"tailscale": stale, "system": {"state": "current", "packages": []}})
        self.assertEqual((found["tone"], found["text"], found["detail"]), ("current", "1.106.3", "Up to date · pacman"))
        # An older reading from the probe does not override the check.
        snapshot["tailscale"]["version"] = "1.104.6"
        self.assertEqual(software.cell("tailscale", snapshot, {"tailscale": stale})["text"], "1.104.7")

    def test_missing_offline_and_a_failed_lookup(self):
        self.assertEqual(updates.tailscale_plan({"status": "online"}, self.OFFICIAL)["state"], "missing")
        self.assertEqual(updates.tailscale_plan({"status": "offline", "tailscale": {"version": "1.104.7"}}, self.OFFICIAL)["state"], "offline")
        unknown = updates.tailscale_plan(self.snapshot("1.104.7", "pacman"), {"tailscale": {"error": "Could not check the official Tailscale release"}})
        self.assertEqual((unknown["state"], unknown["detail"]), ("unknown", "Could not check the official Tailscale release"))


if __name__ == "__main__":
    unittest.main()
