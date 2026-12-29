"""Read-only fleet snapshot for the Android companion, in the Mac observer's schema 1 format.

The document is built from what the app already knows and served on the loopback interface only;
`tailscale serve` (or any HTTPS reverse proxy) is what makes it reachable from the phone.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import re
import threading
import time

from . import jobs
from . import software
from . import timeline
from .sites import method_of
from .probe import udacity_host
from .monitor import (OPTIONAL_STOP_STATES, PRESSURE_LIMITS, clock, crash_issues, duration, io_background_note, issues,
                      presence_summary, regression_cause, service_issues, service_label)

PORT = 8787
PATHS = ("/mobile-feed.json", "/fleetlight/mobile-feed.json")
METRICS_WINDOW_HOURS = 24
METRICS_STEP_SECONDS = 1800
COMPARISON_WINDOWS = (1, 6, 24)
MAX_INCIDENTS = 30
USUALLY_ONLINE = 0.9
MAX_PACKAGES = 60
AVAILABILITY_SLICES = 24
HEALTHY_EVENT = "Connection and services healthy"

REDACTIONS = ((re.compile(r"(?i)https?://\S+"), "[url]"),
              (re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b"), "[address]"),
              (re.compile(r"(?i)\b(?:[0-9a-f]{1,4}:){2,7}[0-9a-f]{0,4}\b"), "[address]"),
              (re.compile(r"(?i)\b[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}\b"), "[account]"),
              (re.compile(r"/(Users|home)/[^/\s]+"), r"/\1/[user]"),
              (re.compile(r"/((?:run/)?media)/[^/\s]+"), r"/\1/[user]"))


def redact(value):
    """Addresses, accounts and home folders never leave this computer, as in the Mac observer's feed."""
    value = str(value or "")
    for pattern, replacement in REDACTIONS:
        value = pattern.sub(replacement, value)
    return value


def iso(moment):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(moment)) if isinstance(moment, (int, float)) and moment > 0 else None


def whole(value):
    return int(round(value)) if isinstance(value, (int, float)) else None


def feed_id(host):
    """The phone keys its own order and comparisons on this; `feed_id` keeps it equal to another observer's."""
    return host.get("feed_id") or host["id"]


def pending(status):
    return isinstance(status, dict) and status.get("state") in ("available", "protected")


def services(data):
    result = []
    optional = data.get("optional_services") or []
    regressions = data.get("service_regressions") or {}
    for spec, state in (data.get("services") or {}).items():
        if state == "unsupported":
            continue
        entry = {"kind": "udacity" if udacity_host(spec) else "service", "name": service_label(spec)}
        detail = (data.get("service_details") or {}).get(spec)
        if state == "active":
            entry.update(state="healthy", detail=redact(detail or "Active"))
        elif spec in optional and state in OPTIONAL_STOP_STATES:
            entry.update(state="ok", detail="Not running (optional)")
        else:
            cause = (" since " + regression_cause(regressions[spec])) if spec in regressions else ""
            entry.update(state=str(state), detail=redact((detail or str(state).capitalize()) + cause))
        result.append(entry)
    return result


def desktop_app(data, checks):
    """ChatGPT desktop app fields, named after Codex for the older Android clients."""
    status = (checks or {}).get("desktop")
    if not isinstance(status, dict) or status.get("state") in (None, "unknown", "disconnected"):
        return {}
    state = {"current": "current", "available": "update-available", "protected": "update-available",
             "missing": "missing"}.get(status.get("state"), "unavailable")
    result = {"codexDesktopAppPlatform": "macos" if data.get("os") == "Darwin" else "linux",
              "codexDesktopAppProvider": status.get("provider"), "codexDesktopAppVersion": status.get("installed"),
              "codexDesktopAppBuild": status.get("installed_build"), "codexDesktopAppAvailableVersion": status.get("latest"),
              "codexDesktopAppState": state, "codexDesktopAppUpdateAvailable": state == "update-available",
              "codexDesktopAppCheckedAt": iso(status.get("checked_at"))}
    if data.get("os") == "Darwin":
        result.update(codexMacAppVersion=status.get("installed"), codexMacAppBuild=status.get("installed_build"))
    return result


def number(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) else None


def cpu_percent(data):
    """Measured where the probe reports it, otherwise load per core; the same figure as the app's CPU ring."""
    value = number(data.get("cpu_percent"))
    if value is not None:
        return max(0, min(100, round(value)))
    load, cpus = number(data.get("load")), number(data.get("cpus"))
    return max(0, min(100, round(100 * load / cpus))) if load is not None and cpus else None


def fan(data):
    value = data.get("fan")
    if not isinstance(value, dict) or not value:
        return None
    if value.get("rpm") is not None:
        return f"{value['rpm']} rpm" if value["rpm"] else "Stopped"
    if value.get("percent") is not None:
        return f"{value['percent']}%"
    return "On" if value.get("running") else "Off"


def presence(data, now):
    """Who is using the computer, without account names or the addresses they connect from."""
    report = data.get("presence")
    if not isinstance(report, dict):
        return None
    summary, in_use = presence_summary(report, now)
    rows = []
    if report.get("desktop"):
        state = ["locked" if report.get("locked") else "unlocked"]
        if report.get("displays_off"):
            state.append("displays off")
        idle = number(report.get("idle_seconds"))
        if idle is not None:
            state.append("idle " + duration(idle) if idle >= 60 else "active now")
        desktop = str(report["desktop"])
        rows.append({"title": desktop if desktop not in ("wayland", "x11", "mir") else "Desktop (" + desktop.capitalize() + ")",
                     "detail": ", ".join(state).capitalize(), "active": not report.get("locked")})
    else:
        rows.append({"title": "Desktop", "detail": "No one signed in at the computer", "active": False})
    stream = report.get("stream")
    if isinstance(stream, dict):
        since = number(stream.get("since"))
        if stream.get("streaming"):
            detail = "Client connected" + (" since " + clock(since) if since else "")
        else:
            detail = "No client" + (" · last stream ended " + time.strftime("%a %H:%M", time.localtime(since)) if since else "")
        rows.append({"title": "Sunshine stream", "detail": detail, "active": bool(stream.get("streaming"))})
    viewers = [item for item in report.get("remote_desktop") or [] if isinstance(item, dict)]
    for item in viewers:
        rows.append({"title": redact(item.get("kind") or "Remote desktop"), "detail": "Viewer connected", "active": True})
    for item in report.get("remote_sessions") or [] if not viewers else []:
        if isinstance(item, dict):
            rows.append({"title": redact(item.get("kind") or "Remote") + " session", "detail": "Open, no viewer connected",
                         "active": False})
    terminals = sum(isinstance(item, dict) for item in report.get("terminals") or [])
    if terminals:
        rows.append({"title": "SSH terminal" + ("s" if terminals > 1 else ""), "detail": str(terminals) + " open", "active": True})
    return {"summary": redact(re.sub(r" from \S+$", "", summary)) if summary else None, "inUse": bool(in_use), "rows": rows}


def pressure(data):
    """Linux stall times as the app's Pressure rows show them, or the Mac's memory pressure level."""
    report = data.get("pressure")
    if not isinstance(report, dict):
        return None
    if "memory_level" in report:
        level = str(report.get("memory_level") or "unknown")
        return [{"name": "Memory pressure", "detail": level.capitalize(),
                 "level": "bad" if level == "critical" else "warning" if level == "warning" else "ok"}]
    rows = []
    for resource, title in (("cpu", "CPU"), ("memory", "Memory"), ("io", "Disk I/O")):
        values = report.get(resource)
        if not isinstance(values, dict):
            continue
        some, full = values.get("some") or {}, values.get("full") or {}
        kind, window, limit, _ = PRESSURE_LIMITS[resource]
        leading = full if kind == "full" else some
        shown, minute = number(leading.get(window)) or 0.0, number(leading.get("avg60")) or 0.0
        detail = "Some waiting: " + " · ".join(f"{label} {number(some.get(key)) or 0.0:.1f}%" for label, key in
                                               (("10 s", "avg10"), ("1 min", "avg60"), ("5 min", "avg300")))
        if full and resource != "cpu":
            detail += " · all stalled " + f"{number(full.get('avg60')) or 0.0:.1f}% over 1 min"
        background = io_background_note(report) if resource == "io" and shown >= limit / 2 else None
        if background:
            detail += " · " + redact(background[0].lower() + background[1:])
        rows.append({"name": title, "percent": round(minute, 1), "detail": detail,
                     "level": "ok" if background else "bad" if shown >= limit else "warning" if shown >= limit / 2 else "ok"})
    return rows or None


def storage(data):
    """Local filesystems, and memory-backed ones once they are half full, as on the app's Storage list."""
    memory_backed = [dict(item, memory=True) for item in data.get("memory_filesystems") or []
                     if isinstance(item, dict) and (number(item.get("percent")) or 0) >= 50]
    rows = []
    for disk in [item for item in data.get("disks") or [] if isinstance(item, dict)][:8] + memory_backed:
        if number(disk.get("percent")) is None:
            continue
        row = {"mount": redact(disk.get("mount") or "?"), "percent": whole(disk["percent"]),
               "freeBytes": whole(disk.get("free")), "totalBytes": whole(disk.get("total")), "memory": bool(disk.get("memory"))}
        rows.append({key: value for key, value in row.items() if value is not None})
    return rows or None


def programs(data, column, value_key):
    """The busiest or largest programs of the last check: [name, value, processes]."""
    rows = []
    for item in ((data.get("processes") or {}).get(column) or [])[:5] if isinstance(data.get("processes"), dict) else []:
        if isinstance(item, (list, tuple)) and len(item) >= 2 and number(item[1]) is not None:
            rows.append({"name": redact(item[0]), value_key: item[1] if value_key == "percent" else whole(item[1]),
                         "count": item[2] if len(item) > 2 and isinstance(item[2], int) else 1})
    return rows or None


def stability(data, now):
    """Crashes, out-of-memory kills and logged errors since boot, with whether any still raises an alert."""
    crashes, errors = data.get("crashes"), data.get("journal_errors")
    if not isinstance(crashes, dict) and not isinstance(errors, dict):
        return None
    result = {}
    if isinstance(crashes, dict):
        items = [item for item in crashes.get("items") or [] if isinstance(item, dict)]
        seen_until = number(data.get("crashes_seen_until")) or 0
        events = [moment for moment in data.get("oom_events") or [] if number(moment) is not None]
        result.update(
            since=iso(crashes.get("since")), crashCount=whole(crashes.get("count", len(items))),
            crashes=[{key: value for key, value in (
                ("name", redact(group["name"])), ("count", group["count"]), ("lastAt", iso(group["last"])),
                ("command", redact(group["command"]) if group["command"] and group["command"] != group["name"] else None),
                ("origin", redact(group["origin"]) if group["origin"] else None), ("reason", group["reason"]))
                if value is not None} for group in timeline.crash_groups(items)],
            crashAlert=bool(crash_issues(crashes, events, now, seen_until)),
            crashesDismissedAt=iso(seen_until) if seen_until and items else None,
            oomKills=crashes.get("oom_kills") if isinstance(crashes.get("oom_kills"), int) else None,
            oomLastAt=iso(max(events)) if events else None)
    if isinstance(errors, dict):
        top = ", ".join(f"{name} {amount}" for name, amount in errors.get("top") or [] if isinstance(name, str))
        result.update(loggedErrors=whole(errors.get("count", 0)), loggedErrorsCapped=bool(errors.get("capped")),
                      loggedErrorSources=redact(top) if top else None)
    return {key: value for key, value in result.items() if value is not None}


def applications(cells):
    """Each program on this computer from the Software table: installed and released versions, and what is holding it."""
    rows = []
    for kind, _ in software.COLUMNS:
        cell = (cells or {}).get(kind)
        if kind == "system" or not isinstance(cell, dict):
            continue
        if not cell.get("installed") and cell.get("tone") in ("absent", "unknown", "offline"):
            continue
        row = {"kind": kind, "name": software.NAMES[kind], "installed": cell.get("installed"), "latest": cell.get("latest"),
               "tone": cell.get("tone"), "detail": redact(cell.get("detail")), "method": cell.get("method"),
               "since": iso(cell.get("since"))}
        rows.append({key: value for key, value in row.items() if value is not None})
    return rows or None


def scheduled_job_reason(job):
    reason = jobs.reason(job)
    if not reason and job.get("state") == "failed" and job.get("result") == "dependency":
        return "A required service or mount was unavailable."
    # A service error can quote credentials. Omit such a line from the phone feed.
    if not reason or re.search(r"(?i)authorization|bearer\s|password|passwd|secret|token|api[_-]?key|private key", reason):
        return None
    return redact(reason)


def mobile_backup(job):
    backup = job.get("backup")
    if not isinstance(backup, dict) or backup.get("kind") not in ("provider", "source", "copy", "archive"):
        return None
    status = backup.get("status")
    result = {"kind": backup["kind"], "status": status if status in
              ("verified", "overdue", "failed", "stopped", "stale") else "unknown"}
    for source, field in (("latest", "backupAt"), ("checked", "checkedAt"), ("verified", "verifiedAt")):
        value = backup.get(source)
        if type(value) in (int, float) and 0 < value < 253402300800:
            result[field] = iso(value)
    return result


def scheduled_jobs(data, now):
    """Custom jobs plus failed or unusually long system jobs, as on the computer's page."""
    quiet = set(data.get("quiet_jobs") or [])
    rows = []
    for job in jobs.jobs_of(data):
        if not jobs.notable(job, now):
            continue
        rows.append({key: value for key, value in (
            ("id", redact(job["id"])), ("name", redact(jobs.title(job))),
            ("backup", mobile_backup(job)), ("custom", jobs.own(job)), ("scheduled", job.get("scheduled")),
            ("state", "running" if job.get("running") else str(job.get("state") or "unknown")),
            ("lastResult", str(job.get("state") or "unknown")), ("alerting", jobs.alerting(job, quiet, now)),
            ("quiet", job["id"] in quiet), ("schedule", redact(jobs.schedule_text(job))),
            ("detail", redact(jobs.outcome_text(job, now))), ("reason", scheduled_job_reason(job)),
            ("lastRunAt", iso(job.get("last"))), ("nextRunAt", iso(job.get("next")) if job.get("scheduled") is not False else None),
            ("failuresInARow", job.get("streak") if job.get("state") == "failed" else None),
            ("lastSuccessAt", iso(job.get("last_success"))), ("runningLong", jobs.running_long(job, now) or None))
            if value is not None})
    rows.sort(key=lambda row: (not row.get("alerting"), not row.get("backup"), row.get("state") != "running", row["name"].casefold()))
    return rows[:24] or None


def system_update(data, checks, cell):
    """The operating system's release and what is waiting to be installed on it, as the Software table's System cell has it.

    state: current, available (see `automatic`), restart, blocked or unknown. `automatic` says something installs it without
    anyone: Fleetlight for Linux packages, macOS itself when the Mac is set to install updates automatically."""
    if not isinstance(cell, dict) or cell.get("tone") in (None, "offline", "absent"):
        return None
    checks = checks if isinstance(checks, dict) else {}
    darwin = data.get("os") == "Darwin"
    reading = checks.get("macos" if darwin else "system")
    reading = reading if isinstance(reading, dict) else {}
    restart = checks.get("restart") if isinstance(checks.get("restart"), dict) else {}
    tone, latest = cell.get("tone"), cell.get("latest")
    items = [str(item.get("title"))[:120] for item in reading.get("items") or [] if isinstance(item, dict) and item.get("title")]
    count = len(items) if darwin else len([name for name in reading.get("packages") or [] if isinstance(name, str)])
    new_release = ("macOS " + latest if darwin else software.next_release(data, reading)) if latest else None
    restart_needed = (bool(reading.get("restart")) if darwin else pending(restart)) or None
    if tone == "current":
        state, summary = "current", "Up to date"
    elif tone == "unknown":
        state, summary = "unknown", "Not checked yet" if not reading else "Check failed"
    elif cell.get("text") == "Restart":
        state, summary = "restart", "Restart to finish updating"
    elif cell.get("text") == "Protected":
        state, summary = "blocked", "Cannot be updated"
    else:
        state = "available"
        what = new_release or ("%d update%s" % (count, "" if count == 1 else "s") if count else "Updates")
        if darwin:
            summary = what + (" · macOS installs it" if tone == "ready" else " · install it in Software Update")
        else:
            summary = what + " ready"
    entry = {"release": redact(cell.get("installed")) if cell.get("installed") else None, "state": state,
             "automatic": (tone == "ready") if state == "available" else None,
             "installer": ("macOS" if darwin else "Fleetlight") if state == "available" and tone == "ready" else None,
             "count": count if state == "available" and count else None, "newRelease": new_release,
             "items": items[:8] or None, "restartRequired": restart_needed, "summary": summary,
             "detail": redact(cell.get("detail")) if cell.get("detail") else None,
             "checkedAt": iso(reading.get("checked_at"))}
    return {key: value for key, value in entry.items() if value is not None}


def host_details(host, data, cells, history, now, checks=None):
    """What the app's page for a computer shows beyond the first-version feed. Every key is optional to the phone."""
    battery = data.get("battery") if isinstance(data.get("battery"), dict) else {}
    network = data.get("network") if isinstance(data.get("network"), dict) else {}
    failed = data.get("failed_units") if isinstance(data.get("failed_units"), list) else []
    slices = history.availability(host["id"], now - 86400, now, AVAILABILITY_SLICES) if history is not None else []
    return {
        "cpuPercent": cpu_percent(data), "uptimeSeconds": whole(data.get("uptime")),
        "kernel": redact(data["kernel"]) if isinstance(data.get("kernel"), str) else None,
        "architecture": data.get("architecture") if isinstance(data.get("architecture"), str) else None,
        "memoryUsedBytes": whole(data.get("memory_used")), "memoryTotalBytes": whole(data.get("memory_total")),
        "diskFreeBytes": whole(data.get("disk_free")), "diskTotalBytes": whole(data.get("disk_total")),
        "swapUsedBytes": whole(data.get("swap_used")), "swapTotalBytes": whole(data.get("swap_total")),
        "batteryTemperatureCelsius": whole(battery.get("temperature")), "fan": fan(data),
        "networkInterface": redact(network["interface"]) if isinstance(network.get("interface"), str) else None,
        "networkWireless": bool(network.get("wireless")) if network.get("interface") else None,
        "presence": presence(data, now), "pressure": pressure(data), "storage": storage(data),
        "topCpu": programs(data, "cpu", "percent"), "topMemory": programs(data, "memory", "bytes"),
        "stability": stability(data, now), "applications": applications(cells),
        "systemUpdate": system_update(data, checks, (cells or {}).get("system")),
        "failedUnits": [redact(unit) for unit in failed[:8]] or None,
        "scheduledJobs": scheduled_jobs(data, now),
        "availability": [None if share is None else round(share, 2) for share in slices]
        if any(share is not None for share in slices) else None,
    }


def host_entry(host, data, checks, availability, version, platform=None, cells=None, history=None, now=None):
    """One computer as the phone shows it. `data` is this session's check, or {} before the first one."""
    status = data.get("status")
    entry = {"id": feed_id(host), "name": host["name"], "isPinned": False, "services": [], "warnings": []}
    week = history.availability(host["id"], (time.time() if now is None else now) - 7 * 86400,
                                time.time() if now is None else now, 1)[0] if history is not None else None
    if week is not None:
        # A computer that is nearly always there going away is news; a laptop asleep is not.
        entry["usuallyOnline"] = week >= USUALLY_ONLINE
    if status != "online":
        state = {"offline": "offline", "access": "access", "unsupported": "attention"}.get(status, "unknown")
        entry.update(platform=platform or "Unknown", state=state, status=state,
                     detail=redact(data.get("error") or "Not checked yet"), checkedAt=iso(data.get("checked_at")),
                     issueTypes=[state] if state in ("offline", "access") else [], health=0 if status else None)
        return {key: value for key, value in entry.items() if value is not None}
    # The Mac observers keep DiagnosticReports in crash history, separate from live host
    # health. Keep the original snapshot for Stability and leave OOM events in the alert check.
    trouble = issues({**data, "crashes": None} if data.get("os") == "Darwin" else data)
    in_services = set(service_issues(data))
    linux = data.get("os") == "Linux"
    updates_ready, restart = linux and pending((checks or {}).get("system")), linux and pending((checks or {}).get("restart"))
    kinds = (["alerts"] if trouble else []) + (["restart"] if restart else []) + (["updates"] if updates_ready else [])
    state = "attention" if trouble else "online"
    distribution = data.get("distribution")
    battery = data.get("battery") if isinstance(data.get("battery"), dict) else {}
    busiest = ((data.get("processes") or {}).get("cpu") or [None])[0]
    swap_total = data.get("swap_total")
    entry.update(
        platform=data.get("os") or "Unknown", state=state, status=state,
        detail=redact("; ".join(trouble)) if trouble else "Root disk " + str(data.get("disk_percent", "?")) + "% used",
        checkedAt=iso(data.get("checked_at")), issueTypes=kinds,
        health=max(0, min(100, round(100 * (1 if availability is None else availability)) - 10 * len(trouble))),
        fullProbeMs=whole(data.get("check_ms")),
        operatingSystem=("macOS " + str(distribution) if data.get("os") == "Darwin" else distribution) if distribution else data.get("os"),
        bootDescription=time.strftime("%Y-%m-%d %H:%M", time.localtime(data["checked_at"] - data["uptime"]))
        if isinstance(data.get("uptime"), (int, float)) and isinstance(data.get("checked_at"), (int, float)) else None,
        diskPercent=whole(data.get("disk_percent")), memoryPercent=whole(data.get("memory_percent")),
        loadAverage=data.get("load") if isinstance(data.get("load"), (int, float)) else None,
        codexCliVersion=data.get("codex") if isinstance(data.get("codex"), str) else None,
        claudeCliVersion=data.get("claude") if isinstance(data.get("claude"), str) else None,
        cpuCount=whole(data.get("cpus")),
        swapPercent=whole(100 * (data.get("swap_used") or 0) / swap_total) if isinstance(swap_total, (int, float)) and swap_total > 0 else None,
        cpuTemperatureCelsius=whole(data.get("cpu_temperature")),
        batteryPercent=whole(battery.get("percent")), batteryState=battery.get("state"),
        failedUnitCount=len(data["failed_units"]) if isinstance(data.get("failed_units"), list) else None,
        topProcess=redact(f"{busiest[0]} {busiest[1]}%") if isinstance(busiest, (list, tuple)) and len(busiest) >= 2 else None,
        fleetlightVersion=version if host.get("local") else None,
        restartRequired=bool(restart) if linux else None,
        services=services(data),
        warnings=[{"kind": "alert", "title": redact(line)} for line in trouble if line not in in_services],
        settling=settling(data),
        reachability=reachability(data),
        **desktop_app(data, checks),
        **host_details(host, data, cells, history, time.time() if now is None else now, checks))
    return {key: value for key, value in entry.items() if value is not None}


def linux_update(host, data, checks):
    """Package state of one Linux computer, from the last update check."""
    system = (checks or {}).get("system") if isinstance((checks or {}).get("system"), dict) else {}
    packages = [name for name in system.get("packages") or [] if isinstance(name, str)]
    ready = pending(system)
    state = "updateAvailable" if ready else "current" if system.get("state") == "current" else "unknown"
    restart = (checks or {}).get("restart") if isinstance((checks or {}).get("restart"), dict) else {}
    # Package names and versions are public; a four-part version would otherwise read as an address.
    held = [{"change": str(item.get("change") or item.get("name") or "").replace(" -> ", " → ")[:160],
             "reason": redact(item.get("reason") or "It cannot be installed yet")}
            for item in system.get("held") or [] if isinstance(item, dict)]
    entry = {"hostId": feed_id(host), "hostName": host["name"], "state": state,
             "detail": redact(system.get("detail") or "Not checked yet"),
             "packageManager": data.get("package_manager"),
             "availableCount": (len(packages) or 1) if ready else 0, "securityCount": 0,
             "snapCount": sum(name.startswith("snap:") for name in packages) if ready else 0,
             "flatpakCount": sum(name.startswith("flatpak:") for name in packages) if ready else 0,
             "restartRequired": pending(restart), "checkedAt": iso(system.get("checked_at")),
             "packages": [name[:120] for name in packages[:MAX_PACKAGES]] if ready and packages else None,
             "held": held or None,
             "restartDetail": redact(restart["detail"]) if isinstance(restart.get("detail"), str) and restart["detail"] else None}
    return {key: value for key, value in entry.items() if value is not None}


def settling(data):
    """Problems the last check saw that have not lasted the alert delay yet; None when there are none."""
    items = [{"title": redact(item["line"]), "since": iso(item["since"])} for item in data.get("settling") or []
             if isinstance(item, dict) and isinstance(item.get("line"), str) and isinstance(item.get("since"), (int, float))]
    return items or None


def reachability(data):
    """A computer not reached for less than the alert delay: the entry is its last good check."""
    retrying = data.get("retrying")
    if not isinstance(retrying, dict) or not isinstance(retrying.get("since"), (int, float)):
        return None
    return {"state": "retrying", "since": iso(retrying["since"]),
            "detail": redact(retrying.get("error") or "SSH connection unavailable")}


def incidents(events, hosts, crashes_apart=False):
    """Status changes, newest first. Repeats of the same line for a computer are folded into the first.
    With `crashes_apart` the crash lines are left out: the timeline sends each crash as an event of its own."""
    known = {host["id"]: host for host in hosts}
    result, last = [], {}
    for event in events or []:
        if not isinstance(event, dict) or event.get("host") not in known or not isinstance(event.get("time"), (int, float)):
            continue
        message = str(event.get("message") or "")
        if crashes_apart and message != HEALTHY_EVENT:
            lines = [line for line in message.split("; ")
                     if not timeline.CRASH_LINE.match(line) and not line.startswith("Out of memory")]
            if not lines and event["host"] not in last:
                # A crash alone is no status change, and nothing came before it to recover from.
                last[event["host"]] = HEALTHY_EVENT
                continue
            message = "; ".join(lines) or HEALTHY_EVENT
        if last.get(event["host"]) == message:
            continue
        last[event["host"]] = message
        host = known[event["host"]]
        healthy = message == HEALTHY_EVENT
        first, _, rest = message.partition("; ")
        result.append({"id": feed_id(host) + "-" + str(int(event["time"] * 1000)), "hostId": feed_id(host),
                       "hostName": host["name"], "kind": "recovered" if healthy else "attention",
                       "severity": "info" if healthy else "warning",
                       "title": "Healthy again" if healthy else redact(first), "detail": redact(rest),
                       "startedAt": iso(event["time"])})
    return result[::-1][:MAX_INCIDENTS]


def happenings(journal, hosts, limit=MAX_INCIDENTS):
    """Crashes, installs and restarts from the timeline, newest first, in the shape of an incident."""
    known = {host["id"]: host for host in hosts}
    kinds = {"crash": ("crashed", "warning"), "install": ("installed", "info"), "restart": ("restarted", "info"),
             "brief": ("brief", "info")}
    entries = [entry for entry in journal or [] if isinstance(entry, dict) and entry.get("kind") in kinds
               and entry.get("host") in known and isinstance(entry.get("time"), (int, float))]
    result = []
    for row in timeline.fold(entries, {ident: host["name"] for ident, host in known.items()}):
        kind, severity = kinds[row["kind"]]
        title = row["title"]
        if row["kind"] == "brief":
            title, detail = timeline.brief_text(row)
        else:
            if row["times"] > 1:
                title += " %d times" % row["times"]
            detail = row["detail"]
        if len(row["hosts"]) > 1:
            detail = row["where"] + (" · " + detail if detail else "")
        host = known[row["hosts"][0]]
        result.append({key: value for key, value in (
            ("id", feed_id(host) + "-" + kind + "-" + str(int(row["time"] * 1000))), ("hostId", feed_id(host)),
            ("hostName", host["name"] if len(row["hosts"]) == 1 else "%d computers" % len(row["hosts"])),
            ("kind", kind), ("severity", severity), ("title", redact(title)), ("detail", redact(detail)),
            ("startedAt", iso(row["time"]))) if value is not None})
    return result[:limit]


def average(values):
    values = [value for value in values if isinstance(value, (int, float))]
    return sum(values) / len(values) if values else None


def metrics(host, rows, now):
    """A day of samples in half-hour steps. Rows follow History.FIELDS: time, up, disk, memory, cpu, load, temperature, ms."""
    buckets = {}
    for row in rows:
        if now - METRICS_WINDOW_HOURS * 3600 <= row[0] <= now:
            buckets.setdefault(int(row[0] // METRICS_STEP_SECONDS), []).append(row)
    result = []
    for key in sorted(buckets):
        columns = list(zip(*buckets[key]))
        up = average(columns[1])
        sample = {"hostId": feed_id(host), "capturedAt": iso(average(columns[0])),
                  "state": "online" if up is None or up >= 0.5 else "offline",
                  "fullProbeMs": whole(average(columns[7])), "diskPercent": whole(average(columns[2])),
                  "memoryPercent": whole(average(columns[3])), "loadAverage": average(columns[5])}
        if sample["loadAverage"] is not None:
            sample["loadAverage"] = round(sample["loadAverage"], 2)
        result.append({key: value for key, value in sample.items() if value is not None})
    return result


def timing_comparisons(host, rows, now):
    """How long a full check took in the last 1, 6 and 24 hours against the period before each."""
    def period(start, end):
        inside = [row for row in rows if start < row[0] <= end and isinstance(row[7], (int, float)) and row[1]]
        mean = average([row[7] for row in inside])
        return whole(mean), len(inside), (inside[-1][0] - inside[0][0]) if len(inside) > 1 else None
    result = []
    for hours in COMPARISON_WINDOWS:
        span = hours * 3600
        current, previous = period(now - span, now), period(now - 2 * span, now - span)
        result.append({"hostId": feed_id(host), "metric": "fullProbe", "windowHours": hours,
                       "currentAverageMs": current[0], "currentSampleCount": current[1], "currentCoverageSeconds": current[2],
                       "previousAverageMs": previous[0], "previousSampleCount": previous[1], "previousCoverageSeconds": previous[2]})
    return result


def agent_quota(usage, enabled=None):
    """Remaining allowance of each coding agent, as the cards at the top of the app. Reset times travel as moments,
    because the wording the app keeps ("4h 2m") is already old when the phone reads it."""
    result = []
    for name, item in (usage or {}).items():
        if not isinstance(item, dict) or (isinstance(enabled, dict) and not enabled.get(name, True)):
            continue
        windows = []
        for window in item.get("windows") or []:
            if isinstance(window, dict) and number(window.get("remaining_percent")) is not None:
                row = {"label": redact(window.get("label") or "window"), "remainingPercent": whole(window["remaining_percent"]),
                       "resetAt": iso(window.get("reset_at"))}
                windows.append({key: value for key, value in row.items() if value is not None})
        renewal = item.get("renewal") if isinstance(item.get("renewal"), dict) else {}
        entry = {"id": str(item.get("id") or name), "name": redact(item.get("name") or str(name).title()),
                 "state": str(item.get("state") or "unknown"), "plan": redact(item["plan"]) if item.get("plan") else None,
                 "remainingPercent": whole(item.get("remaining_percent")),
                 "detail": redact(item["detail"]) if item.get("state") != "ok" and item.get("detail") else None,
                 "stale": redact(item["stale"]) if item.get("stale") else None, "windows": windows,
                 "planCheckedAt": iso(item.get("plan_checked_at")), "subscriptionStatus": item.get("subscription_status"),
                 "pool": redact(item["pool"]) if item.get("pool") else None,
                 "renewalAt": iso(renewal.get("at")), "renewalEnds": bool(renewal.get("ends")) if renewal.get("at") else None,
                 "checkedAt": iso(item.get("checked_at"))}
        result.append({key: value for key, value in entry.items() if value is not None})
    return result


def websites(sites, status):
    """Watched websites and whether each is fresh. Their addresses stay here."""
    result = []
    for site in sites or []:
        if not isinstance(site, dict) or not site.get("id"):
            continue
        found = (status or {}).get(site["id"])
        found = found if isinstance(found, dict) else {}
        entry = {"id": str(site["id"]), "name": redact(site.get("name") or "Website"),
                 "state": str(found.get("state") or "unknown"), "detail": redact(found.get("detail") or "Not checked yet"),
                 "issues": [redact(line) for line in found.get("issues") or [] if isinstance(line, str)],
                 "checkedAt": iso(found.get("checked_at")), "generatedAt": iso(found.get("generated_at")),
                 "productCount": whole(found.get("product_count")), "collectionMethod": method_of(found)}
        result.append({key: value for key, value in entry.items() if value is not None})
    return result


def software_summary(table, installs=None):
    """The Software page in brief: what is not updating, what is on its way, what waits for a publisher, what arrived."""
    if not isinstance(table, dict):
        return None
    headline, tone = software.headline(table)

    def listed(kind):
        rows = []
        for group in software.groups(table, kind):
            row = {"name": group["name"], "latest": group["latest"], "detail": redact(group["detail"]),
                   "reason": redact(group["reason"]) if group["reason"] else None,
                   "hosts": [host["name"] for host in group["hosts"]], "installed": group["installed"] or None,
                   "since": iso(group["since"])}
            rows.append({key: value for key, value in row.items() if value is not None})
        return rows
    recent = [{key: value for key, value in
               {"title": redact(entry["title"]), "hosts": [host["name"] for host in entry["hosts"]], "at": iso(entry["at"]),
                "packages": entry["packages"] or None}.items() if value is not None} for entry in installs or []]
    return {"headline": headline, "tone": tone or "ok", "summary": software.summary(table), "counts": table["counts"],
            "settled": table["settled"], "online": table["online"],
            "stuck": listed("stuck"), "ready": listed("ready"), "waiting": listed("waiting"), "recent": recent}


def running_jobs(jobs, names):
    """Updates and restarts in progress, as the app's banner names them."""
    result = []
    for job in jobs or []:
        host = job.get("host") if isinstance(job, dict) else None
        if not isinstance(host, dict) or not host.get("id"):
            continue
        entry = {"hostId": feed_id(host), "hostName": host.get("name") or host["id"], "kind": str(job.get("kind") or ""),
                 "name": names.get(job.get("kind"), "software"), "phase": redact(job.get("phase") or "Working"),
                 "startedAt": iso(job.get("started_at"))}
        result.append({key: value for key, value in entry.items() if value is not None})
    return result


def document(configuration, snapshots, app_updates, history, version, now=None, refresh_ms=None, last_seen=None,
             agents=None, site_status=None, table=None, installs=None, jobs=None, automatic=None, journal=None,
             alert_after=None):
    """The whole feed. `snapshots` holds this session's checks only, so a computer not checked yet reads as unknown;
    `last_seen` (each computer's last online check) only says what kind of computer an unreachable one is.
    `agents`, `site_status`, `table` (the Software table), `installs` and `jobs` add what the app shows beside the
    computers; a phone that does not know them ignores them."""
    now = time.time() if now is None else now
    hosts = configuration["hosts"]
    label = "v" + version + " (Linux)"
    local = next((host for host in hosts if host.get("local")), hosts[0])
    cells = {row["host"]["id"]: row["cells"] for row in (table or {}).get("rows") or []}
    entries, updates = [], []
    for host in hosts:
        data = snapshots.get(host["id"]) or {}
        seen = data if data.get("status") == "online" else (last_seen or {}).get(host["id"]) or {}
        if data.get("retrying") and seen.get("status") == "online":
            # Not reached for less than the alert delay: the phone sees the last good check, marked as retried.
            data = dict(seen, retrying=data["retrying"])
        checks = app_updates.get(host["id"])
        available = history.availability(host["id"], now - 86400, now, 1)[0]
        entries.append(host_entry(host, data, checks, available, label, platform=seen.get("os"),
                                  cells=cells.get(host["id"]), history=history, now=now))
        if seen.get("os") == "Linux":
            updates.append(linux_update(host, seen, checks))
    states = [entry["state"] for entry in entries]
    extras = {"agents": agent_quota(agents, configuration.get("agents") if isinstance(configuration.get("agents"), dict) else None)
              if agents is not None else None,
              "sites": websites(configuration.get("sites") if isinstance(configuration.get("sites"), list) else [], site_status)
              if site_status is not None else None,
              "software": software_summary(table, installs),
              "jobs": running_jobs(jobs, software.NAMES) if jobs is not None else None,
              "automaticUpdates": bool(automatic) if automatic is not None else None,
              "checkIntervalSeconds": whole(configuration.get("refresh_seconds")),
              "alertHoldSeconds": whole(alert_after) if isinstance(alert_after, int) else None}
    return {
        **{key: value for key, value in extras.items() if value is not None},
        "schemaVersion": 1, "generatedAt": iso(now), "metricsWindowHours": METRICS_WINDOW_HOURS,
        "metricsSampleIntervalSeconds": METRICS_STEP_SECONDS,
        "observer": {"id": feed_id(local), "name": local["name"], "appVersion": label, "status": "reporting",
                     **({"lastRefreshDurationMilliseconds": int(refresh_ms)} if isinstance(refresh_ms, (int, float)) else {})},
        "summary": {"total": len(entries), "online": sum(state in ("online", "attention") for state in states),
                    "offline": states.count("offline"), "accessIssues": states.count("access"), "slowConnections": 0,
                    "alerts": states.count("attention"),
                    "updatesAvailable": sum(item["availableCount"] > 0 for item in updates),
                    "restartRequired": sum(item["restartRequired"] for item in updates)},
        "hosts": entries, "linuxUpdates": updates,
        "incidents": sorted(incidents(history.events, hosts, journal is not None) + happenings(journal, hosts),
                            key=lambda item: item["startedAt"], reverse=True)[:2 * MAX_INCIDENTS],
        "metrics": [sample for host in hosts for sample in metrics(host, history.series.get(host["id"], []), now)],
        "timingComparisons": [item for host in hosts if not host.get("local")
                              for item in timing_comparisons(host, history.series.get(host["id"], []), now)],
    }


def encode(feed):
    return json.dumps(feed, separators=(",", ":"), sort_keys=True).encode()


class FeedServer:
    """Serves the latest published feed on 127.0.0.1. Nothing is served until the first publish."""

    def __init__(self):
        self.payload = None
        self.server = None

    @property
    def running(self):
        return self.server is not None

    def publish(self, payload):
        self.payload = payload

    def start(self, port=PORT):
        if self.server is not None:
            return True
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def reply(self, body):
                payload = owner.payload
                found = self.path.split("?", 1)[0] in PATHS
                code = 404 if not found else 503 if payload is None else 200
                content = payload if code == 200 else b""
                self.send_response(code)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(content)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                if body:
                    self.wfile.write(content)

            def do_GET(self):
                self.reply(True)

            def do_HEAD(self):
                self.reply(False)

            def log_message(self, *_):
                pass

        try:
            self.server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
        except OSError:
            return False
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        return True

    def stop(self):
        server, self.server, self.payload = self.server, None, None
        if server is not None:
            threading.Thread(target=lambda: (server.shutdown(), server.server_close()), daemon=True).start()
