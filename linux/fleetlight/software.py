"""The fleet's software in one table: every program on every computer, and what is keeping one behind.

Everything here reads what the checks already know; nothing talks to a computer.

Each cell of the table has a tone:

  current   the newest release is installed
  ready     a newer release exists and will be installed, by Fleetlight or with the Linux packages
  waiting   a newer release exists, but the channel this computer installs from has not published it
  stuck     a newer release exists and nothing is going to install it
  absent    not installed, or cannot run here
  offline   the computer is not answering; the version is the last one seen
  unknown   not checked yet
"""
import json
import time
from pathlib import Path

from . import config
from .update_job import APP_KINDS, CLI_KINDS, KIND_NAMES, version

COLUMNS = (("cli", "Codex"), ("claude", "Claude"), ("agy", "Antigravity"), ("opencode", "OpenCode"), ("grok", "Grok"),
           ("desktop", "ChatGPT"), ("grokbot", "Grok Bot"), ("tailscale", "Tailscale"), ("system", "System"))
NAMES = {**KIND_NAMES, "tailscale": "Tailscale"}
# What a System cell is about, by operating system; the Software lists name the group after it.
SYSTEM_NAMES = {"Darwin": "macOS", "Linux": "Linux packages"}
# The packages these arrive in where the distribution installs them.
PACKAGES = {"agy": ("antigravity-cli",), "opencode": ("opencode",), "grok": ("grok-cli",), "grokbot": ("grok-bot",),
            "desktop": ("openai-codex-desktop", "chatgpt"), "tailscale": ("tailscale",)}
# Programs Fleetlight installs itself, so one that stays behind is its business.
WATCHED = CLI_KINDS + APP_KINDS
STUCK_AFTER = 6 * 3600
BEHIND = ("ready", "waiting", "stuck")


def installed_version(kind, snapshot):
    """The version the last check of the computer saw, for before the release check has run."""
    if kind in ("desktop", "grokbot", "tailscale"):
        info = snapshot.get({"desktop": "chatgpt"}.get(kind, kind))
        return info.get("version") if isinstance(info, dict) else None
    value = snapshot.get("codex" if kind == "cli" else kind)
    return value if isinstance(value, str) else None


def pending_package(system, kind):
    """Whether the Linux package update that is waiting includes this program."""
    names = PACKAGES.get(kind, ())
    packages = system.get("packages") if isinstance(system, dict) else None
    return any(str(package).split()[0] in names for package in packages or [] if str(package).split())


def duration(seconds):
    hours = int(seconds // 3600)
    if hours < 1:
        return "under an hour"
    if hours < 48:
        return "%d hour%s" % (hours, "" if hours == 1 else "s")
    return "%d days" % (hours // 24)


def release_name(snapshot):
    """The operating system and its release as people say it: "macOS 27.3", "Omarchy 4.6.1", "Linux Mint 22.3"."""
    snapshot = snapshot if isinstance(snapshot, dict) else {}
    distribution = str(snapshot.get("distribution") or "").strip()
    if snapshot.get("os") == "Darwin" and distribution and not distribution.lower().startswith("mac"):
        return "macOS " + distribution
    return distribution or snapshot.get("os") or None


def next_release(snapshot, system):
    """A new release of the operating system itself among the waiting packages, such as "Omarchy 4.7.0"."""
    if not str(release_name(snapshot) or "").startswith("Omarchy"):
        return None
    for change in (system or {}).get("changes") or []:
        parts = str(change).replace("\u2192", "->").split()
        if len(parts) >= 4 and parts[0] == "omarchy" and parts[2] == "->":
            return "Omarchy " + parts[3].rsplit("-", 1)[0]
    return None


def macos_cell(snapshot, plans, online, base):
    """A Mac's own Software Update: what it offers and whether macOS will install it by itself. Fleetlight never does."""
    checked = plans.get("macos") if isinstance(plans.get("macos"), dict) else {}
    release = release_name(snapshot) or "macOS"
    base = {**base, "installed": release, "method": "Software Update", "name": "macOS"}
    if not online:
        return {**base, "tone": "offline", "text": "—", "detail": "Computer is offline · last seen with " + release}
    if checked.get("state") == "current":
        return {**base, "tone": "current", "text": "Current", "detail": release + " · Software Update has nothing to install"}
    if checked.get("state") == "available":
        count = len(checked.get("items") or [])
        latest = checked.get("latest") if version(checked.get("latest")) else None
        text = "macOS " + latest if latest else "%d update%s" % (count, "" if count == 1 else "s") if count else "Updates"
        offered = (checked.get("detail") or "Software Update has updates") + (" · restarts the Mac" if checked.get("restart") else "")
        if checked.get("automatic"):
            return {**base, "tone": "ready", "text": text, "latest": latest, "detail": offered + " · macOS installs it automatically"}
        reason = "Install it from Software Update on the Mac"
        return {**base, "tone": "stuck", "text": text, "latest": latest, "detail": offered + " · " + reason, "reason": reason}
    return {**base, "tone": "unknown", "text": "…", "detail": checked.get("detail") or "Not checked yet"}


def system_cell(snapshot, plans, online):
    system = plans.get("system") if isinstance(plans.get("system"), dict) else {}
    restart = plans.get("restart") if isinstance(plans.get("restart"), dict) else {}
    base = {"kind": "system", "installed": None, "latest": None, "method": system.get("provider"), "since": None, "reason": None,
            "name": SYSTEM_NAMES.get(snapshot.get("os"), "System updates")}
    if snapshot.get("os") == "Darwin":
        return macos_cell(snapshot, plans, online, base)
    release = release_name(snapshot)
    base["installed"] = release
    if not online:
        return {**base, "tone": "offline", "text": "—", "detail": "Computer is offline" + (" · last seen with " + release if release else "")}
    count = len(system.get("packages") or [])
    if system.get("state") == "available":
        upgrade = next_release(snapshot, system)
        detail = system.get("detail") or "Linux package updates are waiting"
        return {**base, "tone": "ready", "text": "%d update%s" % (count, "" if count == 1 else "s") if count else "Updates",
                "latest": upgrade.split()[-1] if upgrade else None, "detail": (upgrade + " · " if upgrade else "") + detail}
    if system.get("state") == "protected":
        return {**base, "tone": "stuck", "text": "Protected", "detail": system.get("detail") or "Linux packages cannot be updated",
                "reason": system.get("detail") or "Linux packages cannot be updated"}
    if restart.get("state") in ("available", "scheduled"):
        return {**base, "tone": "ready", "text": "Restart", "detail": restart.get("detail") or "Restart required"}
    if system.get("state") == "current":
        return {**base, "tone": "current", "text": "Current",
                "detail": (release + " · " if release else "") + "Linux packages are up to date"}
    return {**base, "tone": "unknown", "text": "…", "detail": system.get("detail") or "Not checked yet"}


def cell(kind, snapshot, plans, since=None, now=None, automatic=True, last_job=None):
    """One program on one computer: what to show, in which tone, and why."""
    now = time.time() if now is None else now
    snapshot = snapshot if isinstance(snapshot, dict) else {}
    plans = plans if isinstance(plans, dict) else {}
    online = snapshot.get("status") == "online"
    if kind == "system":
        return system_cell(snapshot, plans, online)
    plan = plans.get(kind) if isinstance(plans.get(kind), dict) else {}
    seen = installed_version(kind, snapshot)
    installed = plan.get("installed") or seen
    latest, state, method = plan.get("latest"), plan.get("state"), plan.get("provider")
    # Computers are probed every minute, releases checked every fifteen. A newer version the probe has seen
    # since the release check (an update made outside Fleetlight) is the one installed.
    if version(seen) and version(installed) and version(seen) > version(installed):
        installed = seen
        if state not in (None, "missing") and version(latest) and version(seen) >= version(latest):
            state = "current"
    base = {"kind": kind, "installed": installed, "latest": latest, "method": method, "since": None, "reason": None}

    def made(tone, detail, reason=None):
        return {**base, "tone": tone, "text": installed or "—", "detail": detail, "reason": reason,
                "since": since if tone in BEHIND else None}

    if not online:
        return made("offline", "Computer is offline" + (" · last seen with " + installed if installed else ""))
    if state == "missing":
        return made("absent", plan.get("detail") or "Not installed")
    if state in (None, "unknown", "checking", "offline"):
        found = made("unknown", plan.get("detail") or "Not checked yet")
        return found if installed else {**found, "text": "…"}
    if state == "current":
        return made("current", "Up to date" + (" · " + method if method else ""))
    newer = (latest or "a newer release") + " is released"
    if state == "waiting":
        return made("waiting", plan.get("detail") or newer)
    if state == "protected":
        reason = plan.get("detail") or "This account cannot replace the application"
        # Protected says who may replace the files; it only matters once there is something newer to install.
        if not (version(latest) and version(installed) and version(latest) > version(installed)):
            return made("current", "Up to date · " + reason)
        return made("stuck", newer + " · " + reason, reason)
    if state == "unsupported":
        reason = plan.get("detail") or "This installation needs a manual update"
        # An application that cannot run the new release here has nothing to be done about it.
        return made("stuck", newer + " · " + reason, reason) if kind in CLI_KINDS else made("waiting", reason)
    if state not in ("available", "packaged"):
        return made("unknown", plan.get("detail") or "Not checked yet")
    packaged = state == "packaged" or (kind == "grokbot" and method != "macOS app")
    if packaged and method == "app-store":
        candidate = plan.get("candidate")
        if not (version(candidate) and version(installed) and version(candidate) > version(installed)):
            return made("waiting", newer + " · the App Store still offers " + (candidate or installed or "the installed one"))
        tone, detail = "ready", newer + " · the App Store installs it"
    elif packaged:
        system = plans.get("system") if isinstance(plans.get("system"), dict) else {}
        candidate = plan.get("candidate")
        offered = bool(version(candidate) and version(installed) and version(candidate) > version(installed))
        if not (pending_package(system, kind) or offered or (kind == "grokbot" and plan.get("packaged"))):
            source = "Omarchy's packages" if snapshot.get("package_manager") == "omarchy" else "this computer's packages"
            return made("waiting", newer + " · " + source + " still offer " + (candidate or installed or "the installed one"))
        tone, detail = "ready", newer + " · comes with the next Linux package update"
    else:
        tone, detail = "ready", newer + (" · installs automatically" if automatic else " · ready to install")
    if automatic and since and now - since >= STUCK_AFTER and kind in WATCHED:
        failed = isinstance(last_job, dict) and last_job.get("kind") == kind and last_job.get("state") == "failed"
        reason = ("The last update failed: " + str(last_job.get("phase") or "see the update log")[:160] if failed
                  else "Automatic updates have not installed it")
        return made("stuck", newer + " · behind for " + duration(now - since) + " · " + reason, reason)
    return made(tone, detail)


def matrix(hosts, snapshots, checks, since=None, now=None, automatic=True, last_jobs=None):
    """The whole table, with what a page needs to head it and to sum it up."""
    now = time.time() if now is None else now
    since, last_jobs = since or {}, last_jobs or {}
    rows = []
    for host in hosts:
        snapshot = snapshots.get(host["id"]) or {}
        plans = checks.get(host["id"]) or {}
        marks = since.get(host["id"]) or {}
        cells = {kind: cell(kind, snapshot, plans, marks.get(kind), now, automatic, last_jobs.get(host["id"]))
                 for kind, _ in COLUMNS}
        rows.append({"host": host, "online": snapshot.get("status") == "online", "cells": cells})
    columns = []
    for kind, title in COLUMNS:
        found = [row["cells"][kind] for row in rows]
        # A program nobody has installed gets no column.
        if kind != "system" and not any(item["installed"] or item["tone"] in ("current",) + BEHIND for item in found):
            continue
        # Each computer's system is its own: macOS and Omarchy releases share no newest one.
        releases = [item["latest"] for item in found if version(item["latest"])] if kind != "system" else []
        columns.append({"kind": kind, "title": title, "name": NAMES[kind],
                        "latest": max(releases, key=version) if releases else None,
                        **{tone: sum(item["tone"] == tone for item in found) for tone in BEHIND}})
    shown = [column["kind"] for column in columns]
    counts = {tone: sum(row["cells"][kind]["tone"] == tone for row in rows for kind in shown)
              for tone in ("current",) + BEHIND}
    settled = sum(row["online"] and not any(row["cells"][kind]["tone"] in BEHIND for kind in shown) for row in rows)
    return {"columns": columns, "rows": rows, "counts": counts, "settled": settled,
            "online": sum(row["online"] for row in rows)}


def groups(table, tone):
    """Cells of one tone gathered by program and reason, for the lists under the table."""
    found = {}
    for row in table["rows"]:
        for column in table["columns"]:
            item = row["cells"][column["kind"]]
            if item["tone"] != tone:
                continue
            key = (column["kind"], item.get("name"), item["latest"], item["reason"] or item["detail"])
            entry = found.setdefault(key, {"kind": column["kind"], "name": item.get("name") or column["name"], "latest": item["latest"],
                                           "detail": item["detail"], "reason": item["reason"], "hosts": [],
                                           "installed": [], "since": item["since"]})
            entry["hosts"].append(row["host"])
            if item["installed"] and item["installed"] not in entry["installed"]:
                entry["installed"].append(item["installed"])
            if item["since"] and (not entry["since"] or item["since"] < entry["since"]):
                entry["since"] = item["since"]
    return list(found.values())


def headline(table):
    counts = table["counts"]

    def some(count, noun):
        return "%d %s%s" % (count, noun, "" if count == 1 else "s")
    if counts["stuck"]:
        return some(counts["stuck"], "update") + (" is" if counts["stuck"] == 1 else " are") + " not happening", "attention"
    if counts["ready"]:
        return some(counts["ready"], "update") + " on the way", None
    if counts["waiting"]:
        return "Everything published is installed", None
    if not table["online"]:
        return "No computer is answering", "offline"
    return "Everything is up to date", None


def summary(table):
    """One line for the sidebar."""
    counts = table["counts"]
    parts = []
    if counts["stuck"]:
        parts.append("%d not updating" % counts["stuck"])
    if counts["ready"]:
        parts.append("%d on the way" % counts["ready"])
    if counts["waiting"]:
        parts.append("%d waiting" % counts["waiting"])
    # The sidebar has room for two.
    return " · ".join(parts[:2]) or "All up to date"


def recent_installs(hosts, histories, limit=8):
    """What was installed lately, across the fleet: one entry per release, with the computers that took it."""
    found = {}
    for host in hosts:
        for record in (histories or {}).get(host["id"]) or []:
            if not isinstance(record, dict) or record.get("state") != "succeeded":
                continue
            kind = record.get("kind")
            when = record.get("finished_at") or record.get("started_at")
            if kind not in KIND_NAMES or not isinstance(when, (int, float)):
                continue
            changes = [item for item in record.get("changes") or [] if isinstance(item, str)]
            if kind == "system":
                # Package updates differ from computer to computer; a day's worth reads as one event.
                key, title = (kind, time.strftime("%Y-%m-%d", time.localtime(when))), "Linux packages"
            else:
                title = next((item for item in changes if item.startswith(KIND_NAMES[kind] + " ")), KIND_NAMES[kind])
                key = (kind, title)
            entry = found.setdefault(key, {"kind": kind, "title": title, "hosts": [], "at": when, "packages": 0})
            if host not in entry["hosts"]:
                entry["hosts"].append(host)
            entry["at"] = max(entry["at"], when)
            if kind == "system":
                entry["packages"] = max(entry["packages"], len(changes))
    return sorted(found.values(), key=lambda entry: entry["at"], reverse=True)[:limit]


def stuck_updates(snapshot, plans, marks=None, now=None, automatic=True, last_job=None):
    """Programs on one computer that nothing is going to update, worded so the wording does not change by the minute."""
    found = []
    for kind in WATCHED:
        item = cell(kind, snapshot, plans, (marks or {}).get(kind), now, automatic, last_job)
        if item["tone"] == "stuck":
            found.append({"kind": kind, "name": NAMES[kind], "reason": item["reason"] or "No update is being installed"})
    return found


class BehindWatch:
    """Since when each program has been behind on each computer while that computer was answering.

    A release that turns up is normally installed within minutes. One that is still waiting six hours later, with
    automatic updates on, is not going to install itself, and the table says so instead of leaving it to be noticed.
    """

    def __init__(self, path=None, persist=True):
        self.path = Path(path or config.state_path().with_name("software-behind.json")) if persist else None
        self.since = {}
        if self.path is not None:
            try:
                data = json.loads(self.path.read_text())
                if isinstance(data, dict):
                    self.since = {str(host): {str(kind): float(moment) for kind, moment in marks.items()
                                              if isinstance(moment, (int, float))}
                                  for host, marks in data.items() if isinstance(marks, dict)}
            except (OSError, ValueError):
                self.since = {}

    def observe(self, hosts, snapshots, checks, now=None):
        now = time.time() if now is None else now
        before = json.dumps(self.since, sort_keys=True)
        known = set()
        for host in hosts:
            ident = host["id"]
            known.add(ident)
            snapshot = snapshots.get(ident) or {}
            plans = checks.get(ident)
            if not snapshot:
                # Not checked yet in this session: what was saved stands.
                continue
            if snapshot.get("status") != "online":
                # The clock starts again when the computer is back: it could not have updated while away.
                self.since.pop(ident, None)
                continue
            if not isinstance(plans, dict):
                continue
            marks = self.since.setdefault(ident, {})
            for kind in WATCHED:
                if cell(kind, snapshot, plans, now=now)["tone"] in ("ready", "stuck"):
                    marks.setdefault(kind, now)
                else:
                    marks.pop(kind, None)
            if not marks:
                self.since.pop(ident, None)
        for ident in [ident for ident in self.since if ident not in known]:
            del self.since[ident]
        if self.path is not None and json.dumps(self.since, sort_keys=True) != before:
            try:
                config.atomic_json(self.path, self.since)
            except OSError:
                pass
        return self.since
