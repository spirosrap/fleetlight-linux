"""Scheduled jobs: systemd timers and a Mac's scheduled launchd agents, worded for the pages, the alerts and the phone.

The probe reads them; this module decides what they mean. No GTK here, so it is tested on its own.
"""
import re
import time

# A job that runs more often than this alerts only once it has failed twice in a row: one miss of a job
# that runs every few minutes is usually a moment without the network.
FREQUENT_SECONDS = 3600
# A failure older than this is listed, not alerted: an agent an uninstalled app left behind can sit failed for months.
STALE_FAILURE_SECONDS = 7 * 86400
# Jobs that repeat this often are not given a next run: it is always a moment away.
CONSTANT_SECONDS = 300
# A run is long once it passes both: this many times its usual length, and its usual length plus this much.
LONG_RUN_FACTOR, LONG_RUN_MARGIN = 3, 1800
WEEKDAYS = {"Mon": "Monday", "Tue": "Tuesday", "Wed": "Wednesday", "Thu": "Thursday", "Fri": "Friday",
            "Sat": "Saturday", "Sun": "Sunday"}
LAUNCHD_WEEKDAYS = ("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
RESULTS = {"timeout": "timed out", "signal": "was stopped by a signal", "core-dump": "crashed", "watchdog": "stopped responding",
           "start-limit-hit": "was started too often", "resources": "could not be started", "oom-kill": "ran out of memory"}
MAX_REASON = 200


def jobs_of(snapshot):
    jobs = snapshot.get("scheduled_jobs") if isinstance(snapshot, dict) else None
    return [job for job in jobs if isinstance(job, dict) and isinstance(job.get("id"), str)] if isinstance(jobs, list) else []


def backup_text(job):
    backup = job.get("backup")
    if not backup:
        return []
    status = {"verified": "Verified", "failed": "Check failed", "overdue": "Overdue",
              "stale": "Check overdue", "stopped": "Checks stopped"}.get(backup.get("status"), "Unverified")
    stamp = lambda value: time.strftime("%d %b %Y %H:%M", time.localtime(value))
    lines = [status]
    if backup.get("latest"):
        kind = "Restore point" if backup.get("kind") == "provider" else "Backup"
        lines[0] += " · " + kind + " " + stamp(backup["latest"])
    if backup.get("verified"):
        lines.append("Last verified " + stamp(backup["verified"]))
    if backup.get("checked") and backup.get("checked") != backup.get("verified"):
        lines.append("Last check " + stamp(backup["checked"]))
    return lines


def title(job):
    """The job's description; a launchd label loses its reverse-domain prefix."""
    name = str(job.get("name") or job.get("id") or "Job")
    if job.get("scope") == "launchd":
        parts = name.split(".")
        if len(parts) > 2 and parts[0] in ("com", "org", "net", "io", "app", "dev", "me", "local"):
            name = ".".join(parts[2:])
        return name
    return name[:-8] if name.endswith(".service") else name


def own(job):
    """Set up by someone on the computer rather than shipped with the system. Omarchy keeps its own timers in /etc."""
    return bool(job.get("own")) and not str(job.get("timer") or "").startswith("omarchy-")


def clock_text(hour, minute):
    return "%02d:%02d" % (hour, minute)


def every_text(seconds):
    seconds = int(seconds or 0)
    if seconds <= 0:
        return None
    if seconds >= 120 and seconds % 60:
        # launchd agents often add a few seconds (3623) so that they do not all start at once.
        seconds = round(seconds / 60) * 60
    if seconds % 86400 == 0:
        days = seconds // 86400
        return "Every day" if days == 1 else "Every week" if days == 7 else "Every %d days" % days
    if seconds % 3600 == 0:
        return "Every hour" if seconds == 3600 else "Every %d h" % (seconds // 3600)
    if seconds % 60 == 0:
        return "Every minute" if seconds == 60 else "Every %d min" % (seconds // 60)
    return "Every %d s" % seconds


def day_list(text):
    """systemd's "Mon,Thu" or "Mon..Fri" in words."""
    if ".." in text:
        first, _, last = text.partition("..")
        return WEEKDAYS.get(first, first) + " to " + WEEKDAYS.get(last, last)
    names = [WEEKDAYS.get(day, day) + "s" for day in text.split(",")]
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]


def calendar_text(expression):
    """A normalised OnCalendar expression ("*-*-* 03:30:00", "Sun *-*-* 04:30:00") in words; the expression when unusual."""
    text = re.sub(r"\s+(UTC|[A-Z][A-Za-z_]+/[A-Za-z_/+-]+)$", "", expression.strip())
    match = re.fullmatch(r"(?:([A-Za-z.,]+) )?(\*|\d{4})-(\*|\d{2})-(\*|\d{2}) ([\d*,./]+):([\d*,./]+):(\d{2})", text)
    if not match:
        return expression
    days, year, month, day, hours, minutes, _seconds = match.groups()
    if year != "*" or month != "*":
        return expression
    if minutes.startswith("*") or "/" in minutes or "," in minutes or ".." in minutes:
        step = re.fullmatch(r"(?:\*|00)/(\d+)", minutes)
        if step and hours == "*" and not days and day == "*":
            return every_text(int(step[1]) * 60)
        if minutes == "*" and hours == "*" and not days and day == "*":
            return "Every minute"
        return expression
    minute = int(minutes)
    if hours == "*":
        when = "Hourly at :%02d" % minute
    elif re.fullmatch(r"\d{2}", hours):
        when = "at " + clock_text(int(hours), minute)
    elif re.fullmatch(r"\d{2}(,\d{2})+", hours):
        times = [clock_text(int(hour), minute) for hour in hours.split(",")]
        when = "at " + ", ".join(times[:-1]) + " and " + times[-1]
    elif re.fullmatch(r"\d{2}\.\.\d{2}", hours):
        first, last = hours.split("..")
        when = "Hourly at :%02d from %s to %s" % (minute, clock_text(int(first), minute), clock_text(int(last), minute))
    else:
        return expression
    if day != "*":
        if not re.fullmatch(r"\d{2}", day):
            return expression
        lead = "Monthly on the " + ordinal(int(day))
        return lead + (" " + when if when.startswith("at") else ", " + when[0].lower() + when[1:])
    if days:
        lead = day_list(days)
        return lead + (" " + when if when.startswith("at") else ", " + when[0].lower() + when[1:])
    return ("Daily " + when) if when.startswith("at") else when


def ordinal(number):
    suffix = "th" if 10 <= number % 100 <= 20 else {1: "st", 2: "nd", 3: "rd"}.get(number % 10, "th")
    return str(number) + suffix


def launchd_text(entry):
    """One StartCalendarInterval dict in words."""
    if not isinstance(entry, dict):
        return None
    minute, hour = entry.get("Minute"), entry.get("Hour")
    if not isinstance(minute, int):
        return "On a calendar schedule"
    when = ("Hourly at :%02d" % minute) if not isinstance(hour, int) else "at " + clock_text(hour, minute)
    if isinstance(entry.get("Day"), int):
        lead = "Monthly on the " + ordinal(entry["Day"])
    elif isinstance(entry.get("Weekday"), int) and 0 <= entry["Weekday"] <= 7:
        lead = LAUNCHD_WEEKDAYS[entry["Weekday"]] + "s"
    else:
        return ("Daily " + when) if when.startswith("at") else when
    return lead + (" " + when if when.startswith("at") else ", " + when[0].lower() + when[1:])


def schedule_text(job):
    schedule = job.get("schedule") if isinstance(job.get("schedule"), dict) else {}
    parts = []
    for entry in schedule.get("calendar") or []:
        text = launchd_text(entry) if job.get("scope") == "launchd" else calendar_text(entry) if isinstance(entry, str) else None
        if text and text not in parts:
            parts.append(text)
    if schedule.get("every"):
        parts.append(every_text(schedule["every"]))
    if not parts and schedule.get("after_start"):
        parts.append("Once after start-up")
    if not parts:
        return "On demand"
    return "; ".join(parts[:2]) + (" and more" if len(parts) > 2 else "")


def when_text(moment, now=None):
    """03:43 today, "yesterday 03:43", "Sun 03:43" within the week, "30 Nov" before that; the same ahead."""
    if not isinstance(moment, (int, float)) or moment <= 0:
        return None
    now = time.time() if now is None else now
    day = time.localtime(moment)
    today = time.localtime(now)
    days = (time.mktime((day.tm_year, day.tm_mon, day.tm_mday, 12, 0, 0, 0, 0, -1))
            - time.mktime((today.tm_year, today.tm_mon, today.tm_mday, 12, 0, 0, 0, 0, -1))) / 86400
    days = round(days)
    stamp = time.strftime("%H:%M", day)
    if days == 0:
        return "today at " + stamp
    if days == -1:
        return "yesterday at " + stamp
    if days == 1:
        return "tomorrow at " + stamp
    if -6 <= days <= 6:
        return time.strftime("%a", day) + " at " + stamp
    return time.strftime("%-d %b", day) + ("" if day.tm_year == today.tm_year else time.strftime(" %Y", day))


def length_text(seconds):
    """A run's length: 4 s, 12 min, 2 h 10 min, 3 d 2 h."""
    if not isinstance(seconds, (int, float)) or seconds < 0:
        return None
    seconds = int(round(seconds))
    if seconds < 60:
        return "%d s" % seconds
    minutes = seconds // 60
    if minutes < 60:
        return "%d min" % minutes
    hours, minutes = divmod(minutes, 60)
    if hours < 24:
        return "%d h" % hours + (" %d min" % minutes if minutes else "")
    days, hours = divmod(hours, 24)
    return "%d d" % days + (" %d h" % hours if hours else "")


def running_since(job):
    running = job.get("running")
    return running if isinstance(running, (int, float)) and not isinstance(running, bool) and running > 0 else None


def running_long(job, now=None):
    """Running far longer than it usually takes; shown, never alerted, as a big night's copy is not a fault."""
    since, usual = running_since(job), job.get("usual")
    if since is None or not isinstance(usual, (int, float)) or usual <= 0:
        return False
    elapsed = (time.time() if now is None else now) - since
    return elapsed > usual * LONG_RUN_FACTOR and elapsed > usual + LONG_RUN_MARGIN


def frequent(job):
    every = (job.get("schedule") or {}).get("every") if isinstance(job.get("schedule"), dict) else None
    return isinstance(every, (int, float)) and 0 < every < FREQUENT_SECONDS


def running(job):
    return bool(running_since(job) or job.get("running") is True)


def alerting(job, quiet=(), now=None):
    """A failed scheduled job is a problem unless it is no longer scheduled, the user said not to warn about it,
    the failure is more than a week old, a frequent job has failed only once, or it is running again."""
    return job.get("state") == "failed" and job.get("id") not in quiet and not unwarned(job, now)


def unwarned(job, now=None):
    """Why a failed job raises no alert, apart from the user's choice; None when it does."""
    if job.get("state") != "failed":
        return None
    if job.get("scheduled") is False:
        return "It is no longer scheduled"
    ended = job.get("ended") or job.get("last")
    if isinstance(ended, (int, float)) and (time.time() if now is None else now) - ended > STALE_FAILURE_SECONDS:
        return "Not warned about: the failure is more than a week old"
    streak = job.get("streak")
    if frequent(job) and isinstance(streak, int) and streak < 2:
        return "Not warned about until it fails twice in a row"
    # A retry in progress is not a failure yet; it is one again only if this run fails too. Jobs that run every
    # few minutes are left out: they would clear and alert again at every run.
    if running(job) and not frequent(job):
        return "Running again after a failed run: a problem again only if this run fails too"
    return None


def issue(job):
    """Worded once per job, so a job that keeps failing is one problem and one notification."""
    return "Scheduled job failed: " + title(job)


def issues(snapshot, now=None):
    quiet = set(snapshot.get("quiet_jobs") or [])
    return [issue(job) for job in jobs_of(snapshot) if alerting(job, quiet, now)]


def exit_text(job):
    code = job.get("exit")
    if isinstance(code, str):
        return {"SIGSEGV": "crashed (invalid memory access)", "SIGABRT": "stopped itself (abort)",
                "SIGILL": "crashed (invalid instruction)", "SIGBUS": "crashed (bus error)",
                "SIGFPE": "crashed (arithmetic error)"}.get(code, "ended by " + code)
    if isinstance(code, int) and code:
        return "exit status %d" % code
    return RESULTS.get(job.get("result"))


def outcome_text(job, now=None):
    """What happened at the last run, in one line."""
    now = time.time() if now is None else now
    if job.get("scheduled") is False:
        lead = "Not loaded" if job.get("scope") == "launchd" else "Not scheduled: its timer is stopped"
        last = when_text(job.get("last"), now)
        return lead + (" · last ran " + last if last else "")
    since = running_since(job)
    if since or job.get("running") is True:
        text = "Running for " + length_text(now - since) + " (started " + when_text(since, now) + ")" if since else "Running now"
        if since and isinstance(job.get("usual"), (int, float)):
            text += " · usually takes " + length_text(job["usual"])
        if job.get("state") == "failed":
            text += " · the run before failed"
        return text
    state = job.get("state")
    ended = when_text(job.get("ended") or job.get("last"), now)
    if state == "failed":
        parts = ["Failed " + (ended or "at its last run")]
        how = exit_text(job)
        if how:
            parts[0] += " (" + how + ")"
        streak = job.get("streak")
        if isinstance(streak, int) and streak > 1:
            parts.append(("%d+" if job.get("streak_capped") else "%d") % streak + " runs in a row")
        if job.get("last_success"):
            parts.append("last good run " + when_text(job["last_success"], now))
        elif isinstance(streak, int) and streak > 1 and job.get("failing_since"):
            parts.append("no good run since at least " + when_text(job["failing_since"], now))
        return " · ".join(parts)
    if state == "ok":
        if job.get("scope") == "launchd":
            return "Last wrote its log " + ended if ended else "Ran without errors"
        took = length_text(job.get("seconds"))
        return "Succeeded " + (ended or "at its last run") + (" · took " + took if took else "")
    last = when_text(job.get("last"), now)
    if job.get("scope") == "launchd":
        return "Last wrote its log " + last if last else "No run recorded"
    return "Last ran " + last + " · result not recorded" if last else "No run recorded yet"


def next_text(job, now=None):
    nxt = job.get("next")
    every = (job.get("schedule") or {}).get("every") if isinstance(job.get("schedule"), dict) else None
    if job.get("scheduled") is False or not isinstance(nxt, (int, float)) or nxt <= 0 \
            or (isinstance(every, (int, float)) and 0 < every <= CONSTANT_SECONDS):
        return None
    now = time.time() if now is None else now
    if nxt <= now:
        return "due now"
    return "next " + when_text(nxt, now)


def tone(job, quiet=(), now=None):
    if alerting(job, quiet, now):
        return "warning"
    if running_long(job, now):
        return "warning"
    if running_since(job) or job.get("running") is True:
        return "accent"
    if job.get("backup") and job["backup"].get("status") != "verified":
        return None
    if job.get("state") == "ok":
        return "good"
    return None


def reason(job):
    text = job.get("reason")
    if not isinstance(text, str) or not text.strip() or job.get("state") != "failed":
        return None
    text = " ".join(text.split())
    if len(text) <= MAX_REASON:
        return text
    cut = text[:MAX_REASON].rsplit(" ", 1)[0]
    return (cut if len(cut) > MAX_REASON // 2 else text[:MAX_REASON]).rstrip(" ,;:") + "…"


def notable(job, now=None):
    """Shown on a computer's page before the system's own jobs: the user's jobs, and any job that failed or runs long."""
    return bool(job.get("backup")) or own(job) or job.get("state") == "failed" or running_long(job, now)


def fleet(hosts, views, now=None):
    """Every job on every computer, for the Scheduled jobs page, with counts."""
    now = time.time() if now is None else now
    rows, counts = [], {"ok": 0, "failed": 0, "running": 0, "long": 0, "unknown": 0, "due": 0, "quiet": 0, "own": 0}
    covered = 0
    for host in hosts:
        data = views.get(host["id"]) or {}
        found = jobs_of(data)
        if found:
            covered += 1
        quiet = set(host.get("quiet_jobs") or [])
        # A computer out of reach keeps its last list on show, but what it says is not news: no alert from it.
        stale = bool(data.get("cached") or data.get("status") != "online")
        for job in found:
            warn = alerting(job, quiet, now) and not stale
            row = {"host": host, "job": job, "own": own(job), "alerting": warn,
                   "quiet": job.get("state") == "failed" and not warn,
                   "running": not stale and running(job),
                   "long": not stale and running_long(job, now), "stale": stale}
            rows.append(row)
            counts["own"] += row["own"]
            if row["alerting"]:
                counts["failed"] += 1
            elif row["quiet"]:
                counts["quiet"] += 1
            elif job.get("state") == "ok":
                counts["ok"] += 1
            else:
                counts["unknown"] += 1
            counts["running"] += row["running"]
            counts["long"] += row["long"]
            nxt = job.get("next")
            if isinstance(nxt, (int, float)) and now <= nxt <= now + 86400 and job.get("scheduled") is not False:
                counts["due"] += 1
    upcoming = sorted((row for row in rows if row["own"] and isinstance(row["job"].get("next"), (int, float))
                       and row["job"]["next"] > now and row["job"].get("scheduled") is not False),
                      key=lambda row: row["job"]["next"])
    return {"rows": rows, "counts": counts, "computers": covered, "next": upcoming[0] if upcoming else None}


def headline(table):
    counts = table["counts"]
    if counts["failed"]:
        return ("1 scheduled job is failing" if counts["failed"] == 1 else "%d scheduled jobs are failing" % counts["failed"]), "attention"
    if counts["long"]:
        return ("1 job is running much longer than usual" if counts["long"] == 1
                else "%d jobs are running much longer than usual" % counts["long"]), "attention"
    if not table["rows"]:
        return "No scheduled jobs found", "quiet"
    return "Every scheduled job ran well", None


def summary(table, now=None):
    """The sidebar's line under Scheduled jobs."""
    counts = table["counts"]
    if counts["failed"]:
        return "1 failing" if counts["failed"] == 1 else "%d failing" % counts["failed"]
    if not table["rows"]:
        return "None found yet"
    upcoming = table.get("next")
    if upcoming:
        moment = upcoming["job"]["next"]
        soon = moment - (time.time() if now is None else now) < 20 * 3600
        return "All ran well · next " + time.strftime("%H:%M" if soon else "%a %H:%M", time.localtime(moment))
    return "All ran well"
