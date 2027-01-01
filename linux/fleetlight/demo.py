"""Fictional screenshot data. Never includes personal infrastructure."""
import re
import time

GIB = 1024**3


def demo_data():
    hosts = [{"id": "local", "name": "This Computer", "local": True, "services": ["tailscaled", "docker"]},
             {"id": "studio", "name": "Studio Mac", "alias": "studio", "services": []},
             {"id": "server", "name": "Home Server", "alias": "server", "services": ["tailscaled"]},
             {"id": "lab", "name": "Lab Workstation", "alias": "lab", "services": []}]
    details = {
        "local": {"hostname": "laptop", "cpu_percent": 18, "cpus": 8, "memory_total": 16 * GIB, "cpu_temperature": 47.0,
                  "battery": {"percent": 86, "state": "discharging", "temperature": 31.5}, "disk_total": 512 * GIB,
                  "processes": {"cpu": [["firefox", 34], ["gnome-shell", 9], ["code", 6]],
                                "memory": [["firefox", int(2.4 * GIB), 14], ["code", int(1.3 * GIB), 9],
                                           ["gnome-shell", int(0.6 * GIB), 1], ["dockerd", int(0.3 * GIB), 1]]}},
        "studio": {"hostname": "studio", "cpu_percent": 9, "cpus": 10, "memory_total": 32 * GIB, "disk_total": 1000 * GIB,
                   "processes": {"cpu": [["Xcode", 22], ["WindowServer", 7]],
                                 "memory": [["Xcode", int(5.1 * GIB), 3], ["Safari", int(2.2 * GIB), 11]]}},
        "server": {"hostname": "server", "cpu_percent": 31, "cpus": 4, "memory_total": 8 * GIB, "cpu_temperature": 52.5,
                   "disk_total": 256 * GIB,
                   "extra_disks": [{"mount": "/srv/media", "total": 4000 * GIB, "free": 1480 * GIB, "percent": 63}],
                   "processes": {"cpu": [["jellyfin", 61], ["postgres", 12]],
                                 "memory": [["jellyfin", int(1.4 * GIB), 1], ["postgres", int(0.9 * GIB), 7]]}},
        "lab": {"hostname": "lab", "cpu_percent": 64, "cpus": 16, "memory_total": 64 * GIB, "cpu_temperature": 68.0,
                "disk_total": 2000 * GIB,
                "processes": {"cpu": [["python3", 780], ["nvidia-smi", 3]],
                              "memory": [["python3", int(21.5 * GIB), 4], ["jupyter-lab", int(0.8 * GIB), 1]]}},
    }
    snapshots = {}
    for index, host in enumerate(hosts):
        extra = dict(details[host["id"]])
        mac = index == 1
        disk_percent, memory_percent = 34 + index * 9, 26 + index * 7
        total, memory_total = extra["disk_total"], extra["memory_total"]
        free = round(total * (100 - disk_percent) / 100)
        snapshots[host["id"]] = {
            "id": host["id"], "status": "online", "os": "Darwin" if mac else "Linux",
            "distribution": "26.1" if mac else "Arch Linux", "checked_at": time.time(),
            "kernel": "25.0.0" if mac else "6.16.4-arch1-1", "architecture": "arm64" if mac else "x86_64",
            "disk_percent": disk_percent, "disk_free": free, "memory_percent": memory_percent,
            "memory_used": round(memory_total * memory_percent / 100), "swap_total": 0, "swap_used": 0,
            "uptime": 182340 + index * 90000, "load": round(extra["cpu_percent"] * extra["cpus"] / 100, 2),
            "codex": "1.0.0", "check_ms": 342 + index * 120, "failed_units": None if mac else [],
            "disks": [{"mount": "/", "total": total, "free": free, "percent": disk_percent}] + extra.pop("extra_disks", []),
            "network": {"interface": "en0" if mac else "enp3s0", "mac": "02:00:00:00:00:0" + str(index + 1),
                        "broadcast": "203.0.113.255", "wireless": False},
            "chatgpt": {"version": "1.0.0", "provider": "macOS app" if mac else "pacman", "status": "installed"},
            "grokbot": ({"version": None, "provider": None, "candidate": None, "status": "not detected"} if mac
                        else {"version": "0.75.8", "provider": "pacman", "candidate": "0.75.8", "status": "current in cached repository"}),
            "tailscale": {"backend_state": "Running", "key_expiry": None, "version": "1.90.2" if index == 2 else "1.88.4",
                          "method": "app-store" if mac else "apt" if index == 2 else "pacman"},
            "services": {s: "active" for s in host["services"]}, "package_manager": None if mac else "pacman",
            "scheduled_jobs": scheduled_jobs(host["id"]), **activity(host["id"], mac), **extra}
    # One problem still inside the alert delay, so the screenshots show what "not alerting yet" looks like.
    snapshots["server"]["settling"] = [{"line": "Disk I/O stalled tasks 38% of the last minute", "since": time.time() - 140}]
    return {"version": 1, "refresh_seconds": 60, "hosts": hosts}, snapshots


def scheduled_jobs(ident):
    """Fictional timers and agents for the Scheduled jobs page: one backup failing, one long run, the rest fine."""
    now = time.time()
    day = 86400

    def at(hour, minute, days=0):
        today = time.localtime(now)
        return time.mktime((today.tm_year, today.tm_mon, today.tm_mday + days, hour, minute, 0, 0, 0, -1))

    def job(ident, name, own=True, calendar=(), every=None, last=None, seconds=None, state="ok", **more):
        found = {"id": ident, "name": name, "scope": "system", "own": own,
                 "schedule": {"calendar": list(calendar), "every": every, "after_start": False},
                 "scheduled": True, "running": None, "last": last, "ended": last + (seconds or 0) if last else None,
                 "seconds": seconds, "state": state, "exit": None, "result": None, "usual": seconds, "streak": 0 if state == "ok" else None,
                 "last_success": last + (seconds or 0) if last and state == "ok" else None, "reason": None}
        found.update(more)
        if "next" not in more and calendar and re.fullmatch(r"\*-\*-\* \d\d:\d\d:00", calendar[0]):
            hour, minute = int(calendar[0][6:8]), int(calendar[0][9:11])
            found["next"] = at(hour, minute, 0 if at(hour, minute) > now else 1)
        found.setdefault("next", None)
        return found

    def system(ident, name, calendar, last, seconds):
        return job(ident, name, own=False, calendar=[calendar], last=last, seconds=seconds)

    stock = [system("man-db.service", "Daily man-db regeneration", "*-*-* 00:00:00", at(0, 4), 5),
             system("plocate-updatedb.service", "Update the plocate database", "*-*-* 00:00:00", at(0, 11), 14),
             system("systemd-tmpfiles-clean.service", "Cleanup of Temporary Directories", "*-*-* 19:47:00", at(19, 47, -1), 1)]
    if ident == "local":
        return [job("home-backup.service", "Back up the home folder to the NAS", calendar=["*-*-* 02:30:00"], last=at(2, 30), seconds=372),
                job("photo-sync.service", "Sync the photo library", every=900, last=now - 420, seconds=38, next=now + 480, scope="user")] + stock
    if ident == "server":
        return [job("db-dump.service", "Nightly database dump", calendar=["*-*-* 03:15:00"], last=at(3, 15), seconds=2, state="failed",
                    exit=1, result="exit-code", streak=3, last_success=at(3, 16, -3), usual=95,
                    reason="pg_dump: error: connection to server on socket \"/run/postgresql/.s.PGSQL.5432\" failed: No such file or directory"),
                job("media-scan.service", "Scan the media library for new files", calendar=["*-*-* *:00:00"], last=now - 1500, seconds=None,
                    running=now - 1500, usual=1140, next=now - 1500 + 3600),
                dict(system("certbot.service", "Certbot", "*-*-* 00,12:00:00", at(0, 0), 3),
                     next=at(12, 0) if at(12, 0) > now else at(0, 0, 1))] + stock
    if ident == "lab":
        started = time.localtime(now - 5 * 3600 - 600)
        since_sunday = (time.localtime(now).tm_wday - 6) % 7
        if at(3, 0, -since_sunday) > now:
            since_sunday += 7
        return [job("dataset-refresh.service", "Refresh the training datasets",
                    calendar=["*-*-* %02d:%02d:00" % (started.tm_hour, started.tm_min)], last=now - 5 * 3600 - 600,
                    running=now - 5 * 3600 - 600, usual=4200, next=now - 5 * 3600 - 600 + day),
                job("pool-scrub.service", "Weekly scrub of the data pool", calendar=["Sun *-*-* 03:00:00"], last=at(3, 0, -since_sunday),
                    seconds=9600, next=at(3, 0, 7 - since_sunday))] + stock
    return [{"id": "com.example.photos-export", "name": "com.example.photos-export", "scope": "launchd", "own": True,
             "schedule": {"calendar": [{"Hour": 23, "Minute": 0}], "every": None, "after_start": False}, "scheduled": True,
             "running": None, "last": at(23, 0, -1), "ended": at(23, 4, -1), "state": "ok", "next": at(23, 0)},
            {"id": "com.example.notes-sync", "name": "com.example.notes-sync", "scope": "launchd", "own": True,
             "schedule": {"calendar": [], "every": 1800, "after_start": False}, "scheduled": True,
             "running": None, "last": now - 600, "ended": now - 600, "state": "ok", "next": now + 1200}]


def activity(ident, mac):
    """Presence, stability and pressure readings for the demo computers."""
    now = time.time()
    boot = now - 2 * 86400
    quiet = {"some": {"avg10": 0.0, "avg60": 0.1, "avg300": 0.2}, "full": {"avg10": 0.0, "avg60": 0.0, "avg300": 0.0}}
    presence = {"local": {"desktop": "Hyprland", "user": "alex", "locked": False, "displays_off": False},
                "studio": {"desktop": "macOS", "user": "alex", "locked": True, "idle_seconds": 5400},
                "server": {"desktop": None},
                "lab": {"desktop": "Hyprland", "user": "sam", "locked": False, "displays_off": False,
                        "stream": {"streaming": True, "since": now - 1500}}}[ident]
    presence = {"idle_seconds": None, "displays_off": None, "stream": None, "remote_desktop": [], "remote_sessions": [],
                "terminals": [], **presence}
    crashes = {"since": boot, "oom_kills": 0, "count": 0, "items": []}
    if ident == "lab":
        crashes.update(count=2, items=[{"at": now - 26 * 3600, "name": "python3", "signal": 11,
                                        "command": "python3 train.py --epochs 40", "unit": "session-12.scope"},
                                       {"at": now - 30 * 3600, "name": "jupyter-lab", "signal": 6,
                                        "command": "jupyter-lab --no-browser", "unit": "jupyter.service"}])
    if mac:
        return {"presence": presence, "crashes": crashes, "pressure": {"memory_level": "normal"}}
    pressure = {"cpu": quiet, "memory": quiet, "io": quiet}
    if ident == "lab":
        pressure = {"cpu": {"some": {"avg10": 38.0, "avg60": 41.5, "avg300": 36.2}, "full": quiet["full"]},
                    "memory": {"some": {"avg10": 6.1, "avg60": 7.4, "avg300": 3.0}, "full": {"avg10": 4.2, "avg60": 5.3, "avg300": 2.1}},
                    "io": quiet}
    return {"presence": presence, "crashes": crashes, "pressure": pressure,
            "journal_errors": {"count": 12, "capped": False, "top": [["kernel", 7], ["bluetoothd", 3], ["wpa_supplicant", 2]]}}


def software_checks(checks, snapshots, tailscale_plan):
    """Fictional variety for the Software page: one stuck update, some on the way, some waiting on a publisher."""
    official = {"tailscale": {"version": "1.90.2", "app_store": "1.88.4"}}
    for ident, plans in checks.items():
        snapshot = snapshots.get(ident, {})
        plans["tailscale"] = tailscale_plan({"status": "online", **snapshot}, official)
        if snapshot.get("os") == "Linux":
            waiting = ident == "server"
            plans["system"] = {"state": "available" if waiting else "current", "provider": "pacman",
                               "detail": "4 package updates" if waiting else "0 package updates",
                               "packages": ["linux", "mesa", "openssl", "curl"] if waiting else []}
            plans["restart"] = {"state": "current", "detail": "No restart requirement detected"}
        elif snapshot.get("os") == "Darwin":
            plans["macos"] = {"state": "available", "latest": "26.1.1", "restart": True, "automatic": True, "checked_at": time.time(),
                              "detail": "macOS Tahoe 26.1.1", "items": [{"title": "macOS Tahoe 26.1.1", "version": "26.1.1", "restart": True}]}
    if "lab" in checks:
        checks["lab"]["claude"].update(state="unsupported", installed="0.9.4", latest="1.0.0", provider="unknown",
                                       detail="This installation method requires a manual update")
    if "server" in checks:
        checks["server"]["opencode"].update(state="missing", installed=None, detail="Not installed")
        checks["server"]["desktop"].update(state="missing", installed=None, detail="Not installed")
    return checks


def install_histories():
    """Fictional recent installs for the Software page."""
    now = time.time()

    def record(kind, hours, *changes):
        return {"id": "", "kind": kind, "state": "succeeded", "phase": "Verified", "started_at": now - hours * 3600 - 40,
                "finished_at": now - hours * 3600, "changes": list(changes)}
    claude, codex = "Claude CLI 0.9.9 → 1.0.0", "Codex CLI 0.9.8 → 1.0.0"
    return {"local": [record("claude", 3, claude), record("cli", 27, codex),
                      record("system", 20, "linux 6.16.3 -> 6.16.4", "mesa 25.2.1 -> 25.2.2", "curl 8.15.0 -> 8.16.0")],
            "studio": [record("claude", 3.1, claude), record("desktop", 50, "ChatGPT 0.9.6 → 1.0.0")],
            "server": [record("claude", 2.9, claude), record("cli", 26.5, codex)],
            "lab": [record("cli", 26.8, codex), record("system", 19.5, "linux 6.16.3 -> 6.16.4", "openssl 3.5.1 -> 3.5.2")]}


def timeline(journal):
    """Fictional entries for the Timeline page: a quiet fleet with one busy night."""
    now = time.time()
    for hours, host, kind, title, detail in (
            (0.6, "lab", "problem", "Claude CLI is not updating: its updater has failed since yesterday", ""),
            (1.4, "server", "brief", "Disk I/O stalled tasks 41% of the last minute", "Cleared after 2 min, before it alerted"),
            (2.4, "server", "brief", "Disk I/O stalled tasks 37% of the last minute", "Cleared after 3 min, before it alerted"),
            (2.9, "server", "install", "Claude CLI 0.9.9 → 1.0.0", ""),
            (4.1, "studio", "brief", "Briefly unreachable", "Back within a minute, before it alerted"),
            (3.0, "local", "install", "Claude CLI 0.9.9 → 1.0.0", ""),
            (3.1, "studio", "install", "Claude CLI 0.9.9 → 1.0.0", ""),
            (5.2, "lab", "cleared", "Healthy again", "Cleared: CPU is saturated: tasks waited 84% of the last 5 minutes"),
            (6.4, "lab", "problem", "CPU is saturated: tasks waited 84% of the last 5 minutes", ""),
            (7.5, "studio", "online", "Back online", "After 6 h 10 min"),
            (13.7, "studio", "offline", "Went offline", "SSH connection unavailable"),
            (19.5, "lab", "install", "2 packages updated", "linux 6.16.3 → 6.16.4, openssl 3.5.1 → 3.5.2"),
            (19.8, "lab", "restart", "Restarted", "The start before this one was 6 d earlier"),
            (20.0, "local", "install", "3 packages updated", "linux 6.16.3 → 6.16.4, mesa 25.2.1 → 25.2.2, curl 8.15.0 → 8.16.0"),
            (26.0, "lab", "crash", "python3 crashed", "invalid memory access · python3 train.py --epochs 40 · from a login session (terminal or SSH)"),
            (26.5, "server", "install", "Codex CLI 0.9.8 → 1.0.0", ""),
            (26.8, "lab", "install", "Codex CLI 0.9.8 → 1.0.0", ""),
            (27.0, "local", "install", "Codex CLI 0.9.8 → 1.0.0", ""),
            (30.0, "lab", "crash", "jupyter-lab crashed", "stopped itself (abort) · jupyter-lab --no-browser · from jupyter.service"),
            (50.0, "studio", "install", "ChatGPT 0.9.6 → 1.0.0", "")):
        journal.add(now - hours * 3600, host, kind, title, detail, now=now)
