"""What happened across the fleet, kept for two weeks.

Problems that began and cleared, computers that went away and came back, crashes with what the program was
running, restarts and installs. The journal is written by the checks as they arrive; the page, the overview's
"since you last looked" card and the phone's Events all read it.
"""
import json
import re
import time

from .config import atomic_json, state_path
from .monitor import crash_issues, duration, hold_duration, issues, problem_key

KEEP = 14 * 86400
LIMIT = 2000
FILTERS = (("all", "All", None), ("problem", "Problems", ("problem", "cleared", "brief")), ("crash", "Crashes", ("crash",)),
           ("install", "Updates", ("install",)), ("restart", "Restarts", ("restart",)),
           ("connection", "Connection", ("offline", "online")))
# Dot colour of each kind on the page.
TONES = {"problem": "warning", "crash": "warning", "cleared": "good", "online": "good", "install": "accent",
         "restart": "accent", "offline": None, "brief": None}
SIGNALS = {4: "invalid instruction", 5: "trap", 6: "stopped itself (abort)", 7: "bus error", 8: "arithmetic error",
           9: "killed", 11: "invalid memory access", 31: "bad system call"}
OFFLINE_LINES = ("SSH connection unavailable", "SSH alias or hostname could not be resolved")
CRASH_LINE = re.compile(r"^(.+) crashed at (\d\d):(\d\d)$")


def crash_reason(signal):
    """A crash's signal in plain words; None when the computer did not say."""
    if not isinstance(signal, int):
        return None
    return SIGNALS.get(signal, "signal " + str(signal))


def crash_origin(unit):
    """Where the program was started: a login session, or the service it ran in."""
    if not isinstance(unit, str) or not unit:
        return None
    if re.fullmatch(r"session-\w+\.scope", unit):
        return "a login session (terminal or SSH)"
    match = re.fullmatch(r"app-(.+?)(?:@[\w-]+)?\.(?:scope|service)", unit)
    if match:
        return "the desktop (" + match[1].replace("\\x2d", "-") + ")"
    return unit


def crash_command(command, limit=160):
    """What the program was running, on one line and short enough to read."""
    if not isinstance(command, str) or not command.strip():
        return None
    command = " ".join(command.split())
    if command.startswith("$'") and command.endswith("'"):
        command = command[2:-1]
    elif command.startswith("$'"):
        command = command[2:]
    return command if len(command) <= limit else command[:limit - 1].rstrip() + "…"


def crash_groups(items, limit=6):
    """Crashes of one program doing one thing, newest first: a shell restart and its crash reporter stay apart."""
    found = {}
    for item in items or []:
        if not isinstance(item, dict) or not isinstance(item.get("at"), (int, float)):
            continue
        name = str(item.get("name") or "A program")
        command = crash_command(item.get("command"))
        group = found.setdefault((name, command), {"name": name, "command": command, "count": 0, "last": 0, "times": [],
                                                   "reason": None, "origin": None})
        group["count"] += 1
        group["times"].append(item["at"])
        if item["at"] >= group["last"]:
            group["last"] = item["at"]
            group["reason"] = crash_reason(item.get("signal")) or group["reason"]
            group["origin"] = crash_origin(item.get("unit")) or group["origin"]
    return sorted(found.values(), key=lambda group: -group["last"])[:limit]


def crash_cause(group):
    """One line under a crashed program: why it stopped, what it was running, where it was started."""
    parts = [group.get("reason"), group.get("command") if group.get("command") != group.get("name") else None,
             "from " + group["origin"] if group.get("origin") else None]
    return " · ".join(part for part in parts if part)


def crash_report(host_name, system, group):
    """A crash written out for pasting somewhere it can be diagnosed."""
    times = sorted(group.get("times") or [group.get("last") or 0])
    lines = [group["name"] + " crashed on " + host_name + (" (" + system + ")" if system else ""),
             "Times: " + str(group["count"]) + ", " + (
                 time.strftime("%a %d %b %H:%M", time.localtime(times[0])) + " to " if len(times) > 1 else "") +
             time.strftime("%a %d %b %H:%M", time.localtime(times[-1]))]
    if group.get("reason"):
        lines.append("How it stopped: " + group["reason"])
    if group.get("command"):
        lines.append("It was running: " + group["command"])
    if group.get("origin"):
        lines.append("Started from: " + group["origin"])
    lines.append("More on that computer: coredumpctl info " + group["name"])
    return "\n".join(lines)


def problem_lines(snapshot):
    """What is wrong with an online computer, without its crashes: those are entries of their own."""
    crashed = set(crash_issues(snapshot.get("crashes"), snapshot.get("oom_events"),
                               seen_until=snapshot.get("crashes_seen_until") or 0))
    return [line for line in issues(snapshot) if line not in crashed]


def install_title(record, names):
    """An install in a few words: the release for a program, the amount for packages."""
    changes = [item for item in record.get("changes") or [] if isinstance(item, str)]
    name = names.get(record.get("kind"), "Software")
    if record.get("state") != "succeeded":
        return name + " update failed", str(record.get("phase") or "")
    if record.get("kind") == "system":
        amount = len(changes)
        title = (str(amount) + " package" + ("" if amount == 1 else "s") + " updated") if amount else "Packages updated"
        shown = [item.replace(" -> ", " → ") for item in changes[:4]]
        return title, ", ".join(shown) + (" and %d more" % (amount - 4) if amount > 4 else "")
    return (changes[0] if changes else name + " updated"), ""


class Journal:
    """Entries, newest last, and what each computer looked like at its last check."""

    def __init__(self, path=None, persist=True):
        self.path = path or state_path().with_name("timeline.json")
        self.persist = persist
        self.entries, self.state, self.keys = [], {}, {}
        self.changed = False
        self.new = True
        if not persist:
            return
        try:
            data = json.loads(self.path.read_text()) if self.path.stat().st_size <= 4_000_000 else {}
            entries, state = data.get("entries"), data.get("state")
            if isinstance(entries, list) and isinstance(state, dict):
                self.entries = [entry for entry in entries if isinstance(entry, dict)
                                and isinstance(entry.get("time"), (int, float)) and isinstance(entry.get("host"), str)
                                and isinstance(entry.get("kind"), str) and isinstance(entry.get("title"), str)]
                self.state = {ident: value for ident, value in state.items() if isinstance(value, dict)}
                self.keys = {entry["key"]: entry for entry in self.entries if entry.get("key")}
                self.new = False
        except (OSError, ValueError, TypeError, AttributeError):
            pass

    def add(self, when, host, kind, title, detail="", key=None, now=None):
        now = time.time() if now is None else now
        if key and key in self.keys:
            known = self.keys[key]
            if detail and len(str(detail)) > len(known.get("detail", "")):
                # First written from a status line, which names only the program, or from the crash reporter
                # that died in the same minute; the fuller account is the one worth keeping.
                known["detail"] = str(detail)[:400]
                self.changed = True
            return False
        if now - when > KEEP:
            return False
        entry = {"time": when, "host": host, "kind": kind, "title": str(title)[:200]}
        if detail:
            entry["detail"] = str(detail)[:400]
        if key:
            entry["key"] = key
            self.keys[key] = entry
        self.entries.append(entry)
        self.changed = True
        return True

    def observe(self, snapshot, now=None):
        """Compare one computer's check with its last one and write down what changed."""
        now = time.time() if now is None else now
        ident = snapshot.get("id")
        if not isinstance(ident, str):
            return
        if snapshot.get("retrying"):
            # Not reached for less than the alert delay: nothing has changed yet as far as anyone is told.
            return
        known = self.state.get(ident)
        state = dict(known or {})
        online = snapshot.get("status") == "online"
        if not online:
            if known and known.get("online"):
                away = snapshot.get("unreachable_since")
                away = away if isinstance(away, (int, float)) and away <= now else now
                self.add(away, ident, "offline", "Went offline", snapshot.get("error") or "", now=now)
                state["away_since"] = away
            state["online"] = False
            if state != known:
                self.state[ident] = state
                self.changed = True
            return
        if known and known.get("online") is False:
            away = state.pop("away_since", None)
            self.add(now, ident, "online", "Back online",
                     "After " + duration(now - away) if isinstance(away, (int, float)) and now - away >= 60 else "", now=now)
        state["online"] = True
        current = {problem_key(line): line for line in problem_lines(snapshot)}
        seen = snapshot.get("first_seen") if isinstance(snapshot.get("first_seen"), dict) else {}
        if known is not None and isinstance(known.get("problems"), dict):
            before = known["problems"]
            for key, line in current.items():
                if key not in before:
                    # Stamped when it began, not when the alert delay ran out.
                    began = seen.get(line)
                    self.add(began if isinstance(began, (int, float)) and began <= now else now, ident, "problem", line,
                             now=now)
            gone = [line for key, line in before.items() if key not in current]
            if gone and not current:
                self.add(now, ident, "cleared", "Healthy again", "Cleared: " + "; ".join(gone), now=now)
            else:
                for line in gone:
                    self.add(now, ident, "cleared", "Cleared: " + line, now=now)
        state["problems"] = current
        boot_id, uptime = snapshot.get("boot_id"), snapshot.get("uptime")
        booted = snapshot["checked_at"] - uptime if isinstance(uptime, (int, float)) and isinstance(
            snapshot.get("checked_at"), (int, float)) else None
        if isinstance(boot_id, str) and boot_id:
            if isinstance(state.get("boot_id"), str) and state["boot_id"] != boot_id:
                last = state.get("booted")
                self.add(booted or now, ident, "restart", "Restarted",
                         "The start before this one was " + duration(booted - last) + " earlier"
                         if booted and isinstance(last, (int, float)) and booted - last >= 60 else "",
                         key="restart:" + ident + ":" + boot_id, now=now)
            if booted and (state.get("boot_id") != boot_id or not isinstance(state.get("booted"), (int, float))):
                # Kept from the first check of a boot: the figure wobbles by a second from check to check.
                state["booted"] = round(booted)
            state["boot_id"] = boot_id
        crashes = snapshot.get("crashes") if isinstance(snapshot.get("crashes"), dict) else {}
        for item in crashes.get("items") or []:
            if isinstance(item, dict) and isinstance(item.get("at"), (int, float)):
                name = str(item.get("name") or "A program")
                group = {"name": name, "command": crash_command(item.get("command")),
                         "reason": crash_reason(item.get("signal")), "origin": crash_origin(item.get("unit"))}
                self.add(item["at"], ident, "crash", name + " crashed", crash_cause(group),
                         key=crash_key(ident, name, item["at"]), now=now)
        for moment in snapshot.get("oom_events") or []:
            if isinstance(moment, (int, float)):
                self.add(moment, ident, "crash", "Out of memory: a program was killed",
                         key="oom:" + ident + ":" + str(int(moment)), now=now)
        if state != known:
            self.state[ident] = state
            self.changed = True

    def add_brief(self, host, item, now=None):
        """A problem that cleared before it alerted: kept, quietly, so a pattern of blips still shows."""
        since, until = item.get("since"), item.get("until")
        if not isinstance(since, (int, float)) or not isinstance(until, (int, float)):
            return False
        lasted = until - since
        if item.get("kind") == "away":
            detail = ("Back within a minute" if lasted < 60 else "Back after " + hold_duration(lasted)) + ", before it alerted"
        else:
            detail = ("Cleared within a minute" if lasted < 60 else "Cleared after " + hold_duration(lasted)) + ", before it alerted"
        return self.add(since, host, "brief", item.get("title") or "A brief problem", detail,
                        key="brief:%s:%s:%d" % (host, problem_key(item.get("title")), int(since)), now=now)

    def add_installs(self, histories, names, now=None):
        """Finished installs as each computer recorded them; the same record arriving again adds nothing."""
        now = time.time() if now is None else now
        for ident, records in (histories or {}).items():
            for record in records if isinstance(records, list) else []:
                if not isinstance(record, dict) or record.get("state") not in ("succeeded", "failed") \
                        or record.get("kind") not in names:
                    continue
                when = record.get("finished_at") or record.get("started_at")
                if not isinstance(when, (int, float)):
                    continue
                title, detail = install_title(record, names)
                self.add(when, ident, "install" if record["state"] == "succeeded" else "problem", title, detail,
                         key="install:%s:%s:%d" % (ident, record["kind"], int(when)), now=now)

    def seed(self, events, now=None):
        """Start a new journal from the status lines the history already holds, so the page is not empty."""
        now = time.time() if now is None else now
        before, away = {}, {}
        for event in sorted((item for item in events or [] if isinstance(item, dict)
                             and isinstance(item.get("time"), (int, float)) and isinstance(item.get("host"), str)),
                            key=lambda item: item["time"]):
            ident, when = event["host"], event["time"]
            message = str(event.get("message") or "")
            if message in OFFLINE_LINES:
                if not away.get(ident):
                    self.add(when, ident, "offline", "Went offline", message, now=now)
                away[ident] = True
                continue
            if away.pop(ident, None):
                self.add(when, ident, "online", "Back online", now=now)
            lines = [] if message == "Connection and services healthy" else [line for line in message.split("; ") if line]
            current = {}
            for line in lines:
                crash = CRASH_LINE.match(line)
                if crash:
                    moment = time.localtime(when)
                    at = time.mktime(moment[:3] + (int(crash[2]), int(crash[3]), 0) + moment[6:])
                    at -= 86400 if at > when + 3600 else 0
                    self.add(at, ident, "crash", crash[1] + " crashed", key=crash_key(ident, crash[1], at), now=now)
                elif not line.startswith("Out of memory"):
                    current[problem_key(line)] = line
            old = before.get(ident, {})
            for key, line in current.items():
                if key not in old:
                    self.add(when, ident, "problem", line, now=now)
            gone = [line for key, line in old.items() if key not in current]
            if gone and not current:
                self.add(when, ident, "cleared", "Healthy again", "Cleared: " + "; ".join(gone), now=now)
            else:
                for line in gone:
                    self.add(when, ident, "cleared", "Cleared: " + line, now=now)
            before[ident] = current
        self.new = False

    def trim(self, known=None, now=None):
        now = time.time() if now is None else now
        kept = [entry for entry in sorted(self.entries, key=lambda entry: entry["time"])
                if now - entry["time"] <= KEEP and (known is None or entry["host"] in known)][-LIMIT:]
        if len(kept) != len(self.entries):
            self.changed = True
        self.entries = kept
        self.keys = {entry["key"]: entry for entry in kept if entry.get("key")}
        if known is not None:
            self.state = {ident: value for ident, value in self.state.items() if ident in known}

    def save(self, known=None):
        if not self.changed:
            return
        self.trim(known)
        if self.persist:
            atomic_json(self.path, {"version": 1, "entries": self.entries, "state": self.state}, indent=None)
        self.changed = False


def crash_key(host, name, at):
    """One crash, the same whether it was read from the computer or from an old status line (to the minute)."""
    return "crash:" + host + ":" + name + ":" + time.strftime("%Y%m%d%H%M", time.localtime(at))


def matching(entries, chosen="all", host=None, since=0):
    kinds = next((kinds for key, _, kinds in FILTERS if key == chosen), None)
    return [entry for entry in entries if (kinds is None or entry["kind"] in kinds)
            and (host is None or entry["host"] == host) and entry["time"] >= since]


def fold(entries, names):
    """Rows for the page, newest first. The same thing repeating on one day is one row with a count, and one
    release installed on several computers is one row naming them."""
    rows, index = [], {}
    for entry in sorted(entries, key=lambda entry: -entry["time"]):
        day = time.strftime("%Y-%m-%d", time.localtime(entry["time"]))
        # Different computers rarely update the same packages; when they do, the detail is the same too.
        across = entry["kind"] == "install"
        if entry["kind"] == "brief":
            # Blips differ in their figures and in how long each lasted; one row per problem and day.
            key = (day, "brief", problem_key(entry["title"]), entry["host"])
        else:
            key = (day, entry["kind"], entry["title"], entry.get("detail", "")) + (() if across else (entry["host"],))
        row = index.get(key)
        if row is None:
            row = index[key] = {"time": entry["time"], "first": entry["time"], "kind": entry["kind"],
                                "title": entry["title"], "detail": entry.get("detail", ""), "hosts": [], "count": 0,
                                "day": day}
            rows.append(row)
        row["count"] += 1
        row["first"] = min(row["first"], entry["time"])
        if entry["host"] not in row["hosts"]:
            row["hosts"].append(entry["host"])
    for row in rows:
        shown = [names.get(ident, ident) for ident in row["hosts"]]
        row["where"] = ", ".join(shown[:4]) + (" and %d more" % (len(shown) - 4) if len(shown) > 4 else "")
        row["times"] = row["count"] if len(row["hosts"]) == 1 else 1
    return rows


def brief_text(row):
    """Title and detail of a folded brief row: the count goes in the detail, not after the figures."""
    if row["times"] > 1:
        return row["title"], "%d times, each cleared before it alerted" % row["times"]
    return row["title"], row["detail"]


def day_label(day, now=None):
    now = time.time() if now is None else now
    if day == time.strftime("%Y-%m-%d", time.localtime(now)):
        return "Today"
    if day == time.strftime("%Y-%m-%d", time.localtime(now - 86400)):
        return "Yesterday"
    return time.strftime("%A %-d %B", time.strptime(day, "%Y-%m-%d"))


def days(rows, now=None):
    """Rows grouped under their day's name, newest day first."""
    grouped = []
    for row in rows:
        if not grouped or grouped[-1][0] != row["day"]:
            grouped.append((row["day"], []))
        grouped[-1][1].append(row)
    return [(day_label(day, now), items) for day, items in grouped]


def counts(entries, since=0):
    found = {"problem": 0, "crash": 0, "install": 0, "restart": 0}
    for entry in entries:
        if entry["time"] >= since and entry["kind"] in found:
            found[entry["kind"]] += 1
    return found


def plural(amount, word):
    return str(amount) + " " + word + ("" if amount == 1 else "es" if word.endswith("sh") else "s")


def digest(entries, since, names):
    """What happened since a moment, in at most four short phrases; empty when nothing did."""
    recent = [entry for entry in entries if entry["time"] >= since]
    parts = []

    def where(kind):
        hosts = []
        for entry in recent:
            if entry["kind"] == kind and entry["host"] not in hosts:
                hosts.append(entry["host"])
        if len(hosts) == 1:
            return " on " + names.get(hosts[0], hosts[0])
        return " on %d computers" % len(hosts) if hosts else ""

    found = counts(recent)
    if found["problem"]:
        parts.append(plural(found["problem"], "new problem") + where("problem"))
    if found["crash"]:
        parts.append(plural(found["crash"], "crash") + where("crash"))
    if found["install"]:
        parts.append(plural(found["install"], "update") + " installed")
    if found["restart"]:
        hosts = [names.get(entry["host"], entry["host"]) for entry in recent if entry["kind"] == "restart"]
        parts.append(hosts[0] + " restarted" if len(set(hosts)) == 1 else "%d computers restarted" % len(set(hosts)))
    return parts


def today_summary(entries, now=None):
    """The sidebar's line under Timeline."""
    now = time.time() if now is None else now
    start = time.mktime(time.localtime(now)[:3] + (0, 0, 0, 0, 0, -1))
    found = counts(entries, start)
    parts = [plural(found["problem"], "problem") if found["problem"] else None,
             plural(found["crash"], "crash") if found["crash"] else None,
             plural(found["install"], "update") if found["install"] else None,
             plural(found["restart"], "restart") if found["restart"] else None]
    parts = [part for part in parts if part]
    return (" · ".join(parts[:3]) + " today") if parts else "Quiet today"
