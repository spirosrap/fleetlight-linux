"""Read-only collector, also sent to remote Python 3 interpreters over SSH.

Keep this module self-contained and compatible with Python 3.9 hosts.
"""
import glob
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import time


def command(args, timeout=4):
    try:
        p = subprocess.run(args, capture_output=True, text=True, timeout=timeout,
                           env={**os.environ, "LC_ALL": "C"})
        return p.stdout.strip() if p.returncode == 0 else ""
    except (OSError, subprocess.TimeoutExpired):
        return ""


def text(path):
    try:
        return Path(path).read_text()
    except OSError:
        return ""


def distribution_name(os_release):
    """PRETTY_NAME plus VERSION_ID when the name carries no version (Omarchy says just "Omarchy")."""
    fields = {}
    for line in os_release.splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            fields[key.strip()] = value.strip().strip('"')
    name = fields.get("PRETTY_NAME") or fields.get("NAME") or ""
    version = fields.get("VERSION_ID") or ""
    if name and version and not any(char.isdigit() for char in name):
        return name + " " + version
    return name


def memory_info(system):
    """Physical memory and swap in bytes, plus the share of memory in use."""
    result = {"memory_percent": None, "memory_total": None, "memory_used": None,
              "swap_total": None, "swap_used": None}
    if system == "Linux":
        values = dict(re.findall(r"^(\w+):\s+(\d+)", text("/proc/meminfo"), re.M))
        total = int(values.get("MemTotal", 0)) * 1024
        available = int(values.get("MemAvailable", 0)) * 1024
        if total:
            result.update(memory_percent=round(100 * (total - available) / total),
                          memory_total=total, memory_used=total - available)
        swap = int(values.get("SwapTotal", 0)) * 1024
        result.update(swap_total=swap, swap_used=max(0, swap - int(values.get("SwapFree", 0)) * 1024))
        return result
    raw = command(["vm_stat"])
    page = re.search(r"page size of (\d+) bytes", raw)
    available = sum(int(v) for v in re.findall(r"Pages (?:free|inactive|speculative):\s+(\d+)", raw))
    total = command(["sysctl", "-n", "hw.memsize"])
    if page and total.isdigit():
        percent = max(0, min(100, round(100 * (1 - available * int(page[1]) / int(total)))))
        result.update(memory_percent=percent, memory_total=int(total),
                      memory_used=max(0, int(total) - available * int(page[1])))
    swap = re.search(r"total = ([\d.]+)M\s+used = ([\d.]+)M", command(["sysctl", "-n", "vm.swapusage"]))
    if swap:
        result.update(swap_total=int(float(swap[1]) * 1024**2), swap_used=int(float(swap[2]) * 1024**2))
    return result


def memory(system):
    return memory_info(system)["memory_percent"]


_cpu_last = None


def cpu_times():
    """Total and idle jiffies from the first line of /proc/stat."""
    try:
        values = [int(v) for v in text("/proc/stat").split("\n", 1)[0].split()[1:9]]
    except ValueError:
        return None
    if len(values) < 4:
        return None
    return sum(values), values[3] + (values[4] if len(values) > 4 else 0)


def cpu_usage(before, after):
    if not before or not after or after[0] <= before[0]:
        return None
    total = after[0] - before[0]
    return max(0, min(100, round(100 * (total - (after[1] - before[1])) / total)))


def cpu_percent(system, cpus=None):
    """CPU in use since the previous call on Linux; the first call has nothing to compare with."""
    global _cpu_last
    if system == "Linux":
        current = cpu_times()
        previous, _cpu_last = _cpu_last, current
        return cpu_usage(previous, current)
    if system == "Darwin":
        try:
            used = sum(float(v) for v in command(["ps", "-A", "-o", "%cpu="]).split())
        except ValueError:
            return None
        return max(0, min(100, round(used / (cpus or os.cpu_count() or 1))))
    return None


_battery_last = {"at": 0.0, "value": None}


def battery_cached(system):
    """Battery charge at most every 30 seconds: reading it asks the embedded controller, which is slow."""
    now = time.time()
    if now - _battery_last["at"] >= 30:
        _battery_last.update(at=now, value=battery(system))
    return _battery_last["value"]


BATTERY_TEMPERATURE_DIR = "/run/battery-temperature"


def battery_temperature(supply, published=BATTERY_TEMPERATURE_DIR):
    """Temperature of a battery pack in Celsius, or None when nothing reports it.

    The kernel's own `temp` attribute comes first. Some laptops keep the value
    only in the embedded controller, which needs root to read; there a helper
    can publish it in a file named after the battery, in the same unit
    (tenths of a degree).
    """
    for source in (supply / "temp", Path(published, supply.name)):
        try:
            value = int(text(source).strip()) / 10
        except ValueError:
            continue
        if -40 < value < 100:
            return round(value, 1)
    return None


def battery(system, root="/sys", published=BATTERY_TEMPERATURE_DIR):
    """Charge of the first battery, or None for computers without one."""
    if system == "Linux":
        for supply in sorted(Path(root, "class/power_supply").glob("BAT*")):
            try:
                percent = int(text(supply / "capacity").strip())
            except ValueError:
                continue
            reading = {"percent": max(0, min(100, percent)),
                       "state": text(supply / "status").strip().lower() or "unknown"}
            temperature = battery_temperature(supply, published)
            if temperature is not None:
                reading["temperature"] = temperature
            return reading
        return None
    if system == "Darwin":
        match = re.search(r"(\d+)%;\s*([A-Za-z ]+);", command(["pmset", "-g", "batt"]))
        if match:
            return {"percent": max(0, min(100, int(match[1]))), "state": match[2].strip().lower()}
    return None


REAL_FILESYSTEMS = ("ext2", "ext3", "ext4", "btrfs", "xfs", "f2fs", "zfs", "bcachefs", "jfs",
                    "ntfs", "ntfs3", "fuseblk", "exfat", "vfat")
SKIPPED_MOUNTS = ("/boot", "/efi", "/snap", "/var/snap", "/var/lib/docker", "/var/lib/containers", "/nix")


def disks(system, mounts=None):
    """Mounted local filesystems of at least 1 GiB, one per device, root first."""
    candidates, seen = [], set()
    if system == "Linux":
        for line in (text("/proc/mounts") if mounts is None else mounts).splitlines():
            parts = line.split()
            if len(parts) < 3 or parts[2] not in REAL_FILESYSTEMS or parts[0] in seen:
                continue
            mount = parts[1].replace("\\040", " ")
            if mount != "/" and (mount + "/").startswith(tuple(prefix + "/" for prefix in SKIPPED_MOUNTS)):
                continue
            seen.add(parts[0])
            candidates.append(mount)
    elif system == "Darwin":
        candidates.append("/")
        for line in command(["df", "-kP"]).splitlines()[1:]:
            parts = line.split(None, 5)
            if (len(parts) == 6 and parts[0].startswith("/dev/") and parts[5].startswith("/Volumes/")
                    and parts[5][9:] not in ("Recovery", "Preboot", "VM", "Update")):
                candidates.append(parts[5])
    result = []
    for mount in sorted(candidates, key=lambda item: item != "/")[:8]:
        try:
            usage = shutil.disk_usage(mount)
        except OSError:
            continue
        if usage.total >= 1024**3:
            result.append({"mount": mount, "total": usage.total, "free": usage.free,
                           "percent": round(100 * usage.used / usage.total)})
    return result


def memory_filesystems(system, mounts=None):
    """Memory-backed filesystems that fill up silently: this user's runtime directory, /tmp and /dev/shm."""
    if system != "Linux":
        return []
    wanted = {"/run/user/" + str(os.getuid()), "/tmp", "/dev/shm"}
    result = []
    for line in (text("/proc/mounts") if mounts is None else mounts).splitlines():
        parts = line.split()
        if len(parts) < 3 or parts[2] != "tmpfs" or parts[1] not in wanted:
            continue
        wanted.discard(parts[1])
        try:
            usage = shutil.disk_usage(parts[1])
        except OSError:
            continue
        if usage.total:
            result.append({"mount": parts[1], "total": usage.total, "free": usage.free,
                           "percent": round(100 * usage.used / usage.total)})
    return sorted(result, key=lambda item: item["mount"])


def process_times(root="/proc"):
    """Name, CPU ticks, resident pages and shared pages of every process, read from /proc without subprocesses.

    Shared pages are the part of the resident ones that is a file or shared memory, which other processes can hold too.
    """
    result = {}
    for path in glob.glob(root + "/[0-9]*/stat"):
        try:
            with open(path) as stream:
                raw = stream.read()
            end = raw.rindex(")")
            fields = raw[end + 2:].split()
            pages = int(fields[21])
            try:
                with open(path + "m") as stream:
                    shared = min(pages, int(stream.read().split()[2]))
            except (OSError, ValueError, IndexError):
                shared = 0
            result[path.split("/")[-2]] = (raw[raw.index("(") + 1:end], int(fields[11]) + int(fields[12]), pages, shared)
        except (OSError, ValueError, IndexError):
            continue
    return result


def program_memory(processes, page):
    """Bytes held by each program and how many processes it runs: {name: [bytes, count]}.

    A browser runs dozens of processes that all map the same program file, so adding their resident sizes counts that
    file once per process and can double the figure. Each process counts for what it holds alone, and the shared part
    is counted once per program, at its largest.
    """
    result, shared = {}, {}
    for name, _used, pages, common in processes:
        entry = result.setdefault(name, [0, 0])
        entry[0] += (pages - common) * page
        entry[1] += 1
        shared[name] = max(shared.get(name, 0), common * page)
    for name, entry in result.items():
        entry[0] += shared[name]
    return result


def top_processes(system, before=None, seconds=0, limit=5):
    """Busiest and largest programs, grouped by name. CPU is a share of one core."""
    cpu, resident = {}, {}
    if system == "Linux":
        ticks = os.sysconf("SC_CLK_TCK")
        page = os.sysconf("SC_PAGE_SIZE")
        own = str(os.getpid())
        processes = {pid: row for pid, row in process_times().items() if pid != own}
        resident = program_memory(processes.values(), page)
        for pid, (name, used, _pages, _shared) in processes.items():
            old = (before or {}).get(pid)
            if old and old[0] == name and used > old[1] and seconds > 0:
                cpu[name] = cpu.get(name, 0) + 100 * (used - old[1]) / ticks / seconds
    elif system == "Darwin":
        own = str(os.getpid())
        for line in command(["ps", "-A", "-o", "pid=", "-o", "pcpu=", "-o", "rss=", "-o", "comm="]).splitlines():
            parts = line.split(None, 3)
            try:
                share, size = float(parts[1]), int(parts[2]) * 1024
            except (ValueError, IndexError):
                continue
            if parts[0] == own:
                continue
            # Some programs rewrite their title to include a user or host name; keep the program only.
            name = os.path.basename(parts[3].strip()).split(":")[0][:40] if len(parts) > 3 else "?"
            entry = resident.setdefault(name, [0, 0])
            entry[0] += size
            entry[1] += 1
            cpu[name] = cpu.get(name, 0) + share
    else:
        return None
    busiest = sorted(((name, round(value)) for name, value in cpu.items() if value >= 4), key=lambda item: -item[1])
    largest = sorted(((name, size, count) for name, (size, count) in resident.items() if size), key=lambda item: -item[1])
    return {"cpu": [list(item) for item in busiest[:limit]], "memory": [list(item) for item in largest[:limit]]}


def failed_units(system):
    """Names of failed system units; None where systemd is not available."""
    if system != "Linux" or not shutil.which("systemctl"):
        return None
    raw = command(["systemctl", "list-units", "--state=failed", "--no-legend", "--plain", "--no-pager"])
    return [line.split()[0] for line in raw.splitlines() if line.split()][:10]


# Scheduled jobs: systemd timers on Linux (the system's and the user's), the user's own scheduled launchd agents on a Mac.
# Journal message IDs systemd writes about units: starting; deactivated successfully; failed with a result; a start job
# finished (done or failed, in JOB_RESULT); a start job failed. The user's manager writes only the first and the last two.
JOB_STARTED, JOB_SUCCEEDED, JOB_FAILED, JOB_FINISHED, JOB_START_FAILED = (
    "7d4958e842da4a758f6c1cdc7b36dcc5", "7ad2d189f7e94e70a38c781354912448", "d9b373ed55a64feb8242e02dbe79a49c",
    "39f53479d3a045ac8e11786248231fbf", "be02cf6855d2428ba40df7e9d022f03d")
JOB_OUTCOMES = (JOB_SUCCEEDED, JOB_FAILED, JOB_FINISHED, JOB_START_FAILED)
# systemd reports one run's end twice ("Deactivated successfully", then "Finished"); reports this close are one.
SAME_RUN_SECONDS = 5
# How far back each job's runs are read, by how often it runs: a few runs of a frequent job are enough, and reading
# a week of a job that runs every minute takes seconds. Jobs that run daily or less often are read over eight days.
JOB_HISTORY_WINDOWS = ((600, 1800), (3600, 3 * 3600), (6 * 3600, 18 * 3600))
JOB_HISTORY_SECONDS = 8 * 86400
MAX_JOBS = 40
MAX_FAILURE_STREAK = 400
DISTRIBUTION_UNITS = ("/usr/lib/", "/lib/", "/usr/share/", "/run/")
ERROR_WORDS = re.compile(r"(?i)error|fail|denied|exception|cannot|can't|could not|unable|not found|refused|timed out|"
                         r"no such|invalid|not writable|permission|fatal")
CRASH_SIGNALS = {4: "SIGILL", 6: "SIGABRT", 7: "SIGBUS", 8: "SIGFPE", 10: "SIGBUS", 11: "SIGSEGV"}


def unit_time(value):
    """A systemd timestamp ("@1796521421", microseconds, or "Sun 2026-12-06 20:34:12 EET") in seconds; None when unset."""
    if isinstance(value, (int, float)):
        return value / 1e6 if value > 0 else None
    value = (value or "").strip()
    if value.startswith("@"):
        try:
            return float(value[1:]) or None
        except ValueError:
            return None
    match = re.match(r"(?:[A-Za-z]{3} )?(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})", value)
    if not match:
        return None
    try:
        return time.mktime(time.strptime(match[1], "%Y-%m-%d %H:%M:%S"))
    except (ValueError, OverflowError):
        return None


def unit_blocks(raw):
    """`systemctl show` output for several units, by unit name. Timer lists (TimersCalendar) keep every entry."""
    found, current = {}, {}
    for line in raw.splitlines() + [""]:
        if not line.strip():
            if current.get("Id"):
                found[current["Id"]] = current
            current = {}
        elif "=" in line:
            key, value = line.split("=", 1)
            if key.startswith("Timers"):
                current.setdefault(key, []).append(value)
            else:
                current[key] = value
    return found


def timer_schedule(timer):
    """What a timer runs on: calendar expressions and repeat intervals, as systemd normalised them."""
    calendar = []
    for entry in timer.get("TimersCalendar") or []:
        match = re.search(r"OnCalendar=(.*?) ;", entry)
        if match:
            calendar.append(match[1].strip())
    every, startup = None, False
    for entry in timer.get("TimersMonotonic") or []:
        match = re.search(r"On(\w+)USec=([^;]+?) ;", entry)
        if not match:
            continue
        if match[1] in ("UnitActive", "UnitInactive"):
            every = timespan(match[2]) or every
        else:
            startup = True
    return {"calendar": calendar[:4], "every": every, "after_start": startup and not calendar and not every}


def timer_period(schedule, next_at=None, last_at=None):
    """Roughly how often a timer fires, in seconds; 0 when it runs daily or less often. The calendar is read before
    the gap between the last and next run, which a random delay can make look like minutes for a daily job."""
    if schedule.get("every"):
        return schedule["every"]
    periods = []
    for expression in schedule.get("calendar") or []:
        match = re.search(r"(\S+):(\S+):\S+(?:\s+\S+)?$", expression)
        if not match:
            continue
        hours, minutes = match.groups()
        if "*" in minutes or "/" in minutes or "," in minutes:
            periods.append(600)
        elif hours == "*" or ".." in hours or "/" in hours:
            periods.append(3600)
        elif "," in hours:
            periods.append(86400 // (hours.count(",") + 1))
        else:
            periods.append(0)
    if periods:
        return min((period for period in periods if period), default=0)
    return next_at - last_at if next_at and last_at and next_at > last_at else 0


def timespan(text):
    """systemd's "1h 30min" or "2min" in seconds."""
    units = {"us": 1e-6, "ms": 1e-3, "s": 1, "sec": 1, "min": 60, "m": 60, "h": 3600, "hr": 3600, "d": 86400,
             "w": 604800, "month": 2629800, "y": 31557600}
    total = 0.0
    for amount, unit in re.findall(r"([\d.]+)\s*([a-z]+)", text or ""):
        if unit not in units:
            return None
        total += float(amount) * units[unit]
    return round(total) or None


def journal_entries(arguments, timeout=5):
    raw = command(["journalctl", "-q", "--no-pager", "-o", "json"] + arguments, timeout=timeout)
    entries = []
    for line in raw.splitlines():
        try:
            entry = json.loads(line)
            entry["at"] = int(entry["__REALTIME_TIMESTAMP"]) / 1e6
        except (ValueError, KeyError, TypeError):
            continue
        entries.append(entry)
    return entries


def unit_matches(units, user):
    return (["--user"] if user else ["_PID=1"]) + [("USER_UNIT=" if user else "UNIT=") + unit for unit in units]


def job_succeeded(entry):
    """True for a report of a run that ended well, False for one that failed, None for anything else."""
    kind = entry.get("MESSAGE_ID")
    if kind == JOB_FINISHED:
        return entry.get("JOB_RESULT") == "done"
    return {JOB_SUCCEEDED: True, JOB_FAILED: False, JOB_START_FAILED: False}.get(kind)


def outcome_matches():
    return ["MESSAGE_ID=" + kind for kind in JOB_OUTCOMES]


def job_runs(units, user, since):
    """Each unit's runs read from the journal, oldest first: {"start", "end", "ok", "result"}."""
    if not units:
        return {}
    # No -n here: with --since it makes journalctl walk back through every match first (1.5 s instead of 0.01 s).
    entries = journal_entries(["--since=@" + str(int(since)), "--output-fields=MESSAGE_ID,UNIT,USER_UNIT,UNIT_RESULT,JOB_RESULT"]
                              + unit_matches(units, user) + ["MESSAGE_ID=" + JOB_STARTED] + outcome_matches())
    runs, started = {}, {}
    for entry in sorted(entries, key=lambda item: item["at"]):
        unit = entry.get("USER_UNIT" if user else "UNIT")
        if unit not in units:
            continue
        if entry.get("MESSAGE_ID") == JOB_STARTED:
            started[unit] = entry["at"]
            continue
        ok = job_succeeded(entry)
        if ok is None:
            continue
        previous = (runs.get(unit) or [None])[-1]
        if unit not in started and previous and entry["at"] - previous["end"] <= SAME_RUN_SECONDS:
            if not ok:
                previous["ok"] = False
                previous["result"] = previous["result"] or entry.get("UNIT_RESULT") or entry.get("JOB_RESULT")
            continue
        runs.setdefault(unit, []).append({"start": started.pop(unit, None), "end": entry["at"], "ok": ok,
                                          "result": None if ok else entry.get("UNIT_RESULT") or entry.get("JOB_RESULT")})
    return runs


def failure_streak(unit, user):
    """Failed runs since the last good one, newest first, however far back the journal goes."""
    entries = journal_entries(["-r", "-n", str(MAX_FAILURE_STREAK), "--output-fields=MESSAGE_ID,JOB_RESULT"]
                              + unit_matches([unit], user) + outcome_matches())
    count, first_failure, counted = 0, None, None
    for entry in entries:
        ok = job_succeeded(entry)
        if ok is None:
            continue
        if ok:
            return {"streak": count, "last_success": entry["at"], "failing_since": first_failure}
        if counted is None or counted - entry["at"] > SAME_RUN_SECONDS:
            count += 1
            counted = first_failure = entry["at"]
    if not count:
        return {}
    return {"streak": count, "last_success": None, "failing_since": first_failure,
            "streak_capped": len(entries) >= MAX_FAILURE_STREAK}


def json_message(value, depth=0):
    """The first error, else message, in a JSON log line, looking a few levels in."""
    if not isinstance(value, dict) or depth > 3:
        return None
    for key in ("error", "message", "msg"):
        if isinstance(value.get(key), str) and value[key].strip():
            return value[key].strip()
    for inner in value.values():
        found = json_message(inner, depth + 1)
        if found:
            return found
    return None


def failure_reason(lines):
    """The line most likely to say why a run failed: a Python exception's own line, else the first that sounds like an
    error. A log line written as JSON is read for its message."""
    plain, structured = [], []
    for line in lines:
        if not isinstance(line, str):
            continue
        line = line.rstrip()
        if line.lstrip().startswith("{"):
            try:
                inner = json.loads(line[line.index("{"):])
            except ValueError:
                inner = None
            if isinstance(inner, dict):
                message = json_message(inner)
                if message:
                    structured.append(message)
                continue
        if line.strip():
            plain.append(line)
    if any(line.startswith("Traceback (most recent call last)") for line in plain):
        raised = [line for line in plain if not line[0].isspace() and not line.startswith("Traceback")]
        if raised:
            return raised[-1].strip()[:240]
    errors = [line.strip() for line in plain if ERROR_WORDS.search(line)] + [line for line in structured if ERROR_WORDS.search(line)]
    pick = errors[0] if errors else (structured or [line.strip() for line in plain] or [None])[-1]
    return pick[:240] if pick else None


def run_output(unit, user, start, end):
    """What a run wrote to the journal, oldest first."""
    if not start:
        start = end - 600
    entries = journal_entries(["--since=@" + str(int(start) - 1), "--until=@" + str(int(end) + 2), "--output-fields=MESSAGE", ("--user" if user else "_SYSTEMD_UNIT=" + unit)]
                              + (["_SYSTEMD_USER_UNIT=" + unit] if user else []))
    return [entry.get("MESSAGE") for entry in entries]


def systemd_jobs(user=False, now=None):
    now = time.time() if now is None else now
    scope = ["--user"] if user else []
    if user and not os.environ.get("XDG_RUNTIME_DIR"):
        os.environ["XDG_RUNTIME_DIR"] = "/run/user/" + str(os.getuid())
    raw = command(["systemctl"] + scope + ["list-timers", "--all", "--output=json", "--no-pager"])
    try:
        listed = json.loads(raw) if raw else []
    except ValueError:
        listed = []
    if not isinstance(listed, list):
        listed = []
    timers = {}
    for item in listed:
        if isinstance(item, dict) and isinstance(item.get("unit"), str) and isinstance(item.get("activates"), str):
            timers[item["unit"]] = {"service": item["activates"], "next": unit_time(item.get("next") or 0),
                                    "last": unit_time(item.get("last") or 0)}
    if not timers:
        return []
    names = list(timers)[:MAX_JOBS]
    services = [timers[name]["service"] for name in names]
    properties = ("--property=Id,Description,FragmentPath,ActiveState,SubState,Result,ExecMainStatus,ExecMainCode,"
                  "ExecMainStartTimestamp,ExecMainExitTimestamp,TimersCalendar,TimersMonotonic")
    # Before systemd 248 there is no --timestamp; unit_time reads the local wording as well.
    shown = unit_blocks(command(["systemctl"] + scope + ["show", "--timestamp=unix", "--no-pager", properties] + names + services, timeout=6)
                        or command(["systemctl"] + scope + ["show", "--no-pager", properties] + names + services, timeout=6))
    # The journal is read for the user's own jobs and for any other that systemd reports failed; the distribution's
    # jobs that ran well are described by systemd alone.
    windows = {}
    for name in names:
        timer, unit = timers[name], timers[name]["service"]
        path = shown.get(name, {}).get("FragmentPath") or ""
        if (path and not path.startswith(DISTRIBUTION_UNITS)) or shown.get(unit, {}).get("ActiveState") == "failed" \
                or shown.get(unit, {}).get("Result") not in (None, "", "success"):
            period = timer_period(timer_schedule(shown.get(name, {})), timer["next"], timer["last"])
            window = next((seconds for limit, seconds in JOB_HISTORY_WINDOWS if 0 < period <= limit), JOB_HISTORY_SECONDS)
            windows.setdefault(window, []).append(unit)
    runs = {}
    for window, units in sorted(windows.items()):
        runs.update(job_runs(units, user, now - window))
    jobs = []
    for name in names:
        timer, unit = shown.get(name, {}), timers[name]["service"]
        service = shown.get(unit, {})
        path = timer.get("FragmentPath") or service.get("FragmentPath") or ""
        job = {"id": unit, "timer": name, "scope": "user" if user else "system",
               "name": (service.get("Description") or timer.get("Description") or unit)[:120],
               "own": bool(path) and not path.startswith(DISTRIBUTION_UNITS),
               "schedule": timer_schedule(timer), "next": timers[name]["next"],
               "scheduled": timer.get("ActiveState") == "active", "running": None,
               "last": timers[name]["last"], "state": "unknown", "ended": None, "seconds": None, "exit": None,
               "result": None, "usual": None, "streak": None, "last_success": None, "reason": None}
        active = service.get("ActiveState")
        if active in ("activating", "deactivating", "reloading") or (active == "active" and service.get("SubState") == "running"):
            job["running"] = unit_time(service.get("ExecMainStartTimestamp")) or job["last"] or now
        history = runs.get(unit) or []
        finished = {"start": None}
        if history:
            finished = history[-1]
            job.update(state="ok" if finished["ok"] else "failed", ended=finished["end"],
                       result=None if finished["ok"] else finished["result"],
                       seconds=round(finished["end"] - finished["start"]) if finished["start"] else None)
            if finished["start"]:
                job["last"] = max(job["last"] or 0, finished["start"])
            good = sorted(run["end"] - run["start"] for run in history if run["ok"] and run["start"])
            job["usual"] = round(good[len(good) // 2]) if good else None
            successes = [run["end"] for run in history if run["ok"]]
            job["last_success"] = successes[-1] if successes else None
            failures = 0
            for run in reversed(history):
                if run["ok"]:
                    break
                failures += 1
            job["streak"] = failures
            job["runs"] = len(history)
        elif service.get("Result") and (service.get("ExecMainStartTimestamp") or "").strip():
            # No journal to read (or nothing in it): systemd's own record of this boot's last run.
            ok = service.get("Result") == "success"
            ended = unit_time(service.get("ExecMainExitTimestamp"))
            started = unit_time(service.get("ExecMainStartTimestamp"))
            job.update(state="ok" if ok else "failed", ended=ended, result=None if ok else service.get("Result"),
                       seconds=round(ended - started) if ended and started and ended >= started else None)
        if job["state"] == "failed":
            status = service.get("ExecMainStatus")
            # systemd keeps the exit status of this boot's last run only; it belongs to the failure if the times agree.
            if status and status.isdigit() and job["ended"] and abs((unit_time(service.get("ExecMainExitTimestamp")) or 0) - job["ended"]) < 5:
                job["exit"] = int(status) if service.get("ExecMainCode") in ("1", None) else CRASH_SIGNALS.get(int(status), "signal " + status)
            if job["last_success"] is None or job["streak"] == len(history):
                job.update(failure_streak(unit, user))
            job["reason"] = failure_reason(run_output(unit, user, finished["start"], job["ended"])) if job["ended"] else None
        jobs.append(job)
    return jobs


def calendar_next(entries, now):
    """The next time a launchd StartCalendarInterval fires, from a dict or a list of dicts, within a year."""
    entries = [entry for entry in (entries if isinstance(entries, list) else [entries]) if isinstance(entry, dict)]
    best = None
    start = time.localtime(now)
    for entry in entries:
        for offset in range(0, 367):
            day = time.localtime(time.mktime((start.tm_year, start.tm_mon, start.tm_mday + offset, 12, 0, 0, 0, 0, -1)))
            weekday = (day.tm_wday + 1) % 7
            if entry.get("Month") not in (None, day.tm_mon) or entry.get("Day") not in (None, day.tm_mday):
                continue
            if entry.get("Weekday") is not None and entry["Weekday"] % 7 != weekday:
                continue
            hours = [entry["Hour"]] if isinstance(entry.get("Hour"), int) else range(24)
            minutes = [entry["Minute"]] if isinstance(entry.get("Minute"), int) else range(60)
            found = None
            for hour in hours:
                for minute in minutes:
                    moment = time.mktime((day.tm_year, day.tm_mon, day.tm_mday, hour, minute, 0, 0, 0, -1))
                    if moment > now:
                        found = moment
                        break
                if found:
                    break
            if found:
                best = found if best is None else min(best, found)
                break
    return best


def log_lines(path, size=8192):
    """The last whole lines a job wrote to one of its log files."""
    try:
        with open(path, "rb") as stream:
            stream.seek(0, os.SEEK_END)
            start = max(0, stream.tell() - size)
            stream.seek(start)
            lines = stream.read().decode("utf-8", "replace").splitlines()
    except OSError:
        return []
    # A read that starts inside the file starts inside a line.
    return (lines[1:] if start else lines)[-60:]


def launchd_jobs(folder=None, now=None):
    """The user's own launchd agents that run on a schedule, with their last exit status."""
    now = time.time() if now is None else now
    folder = Path(folder) if folder else Path.home() / "Library/LaunchAgents"
    listed = {}
    for line in command(["launchctl", "list"]).splitlines()[1:]:
        parts = line.split("\t")
        if len(parts) == 3:
            listed[parts[2]] = (parts[0], parts[1])
    jobs = []
    try:
        paths = sorted(folder.glob("*.plist"))
    except OSError:
        paths = []
    for path in paths[:120]:
        try:
            with open(path, "rb") as stream:
                plist = plistlib.load(stream)
        except Exception:
            continue
        label = plist.get("Label") if isinstance(plist, dict) else None
        calendar, interval = plist.get("StartCalendarInterval") if label else None, plist.get("StartInterval") if label else None
        if not isinstance(label, str) or (calendar is None and not isinstance(interval, int)):
            continue
        logs = [plist.get(key) for key in ("StandardErrorPath", "StandardOutPath") if isinstance(plist.get(key), str)]
        written = []
        for log in logs:
            try:
                written.append((os.stat(log).st_mtime, log))
            except OSError:
                pass
        last = max(written)[0] if written else None
        pid, status = listed.get(label, ("-", None))
        job = {"id": label, "scope": "launchd", "name": label, "own": True,
               "schedule": {"calendar": calendar if isinstance(calendar, list) else [calendar] if isinstance(calendar, dict) else [],
                            "every": interval if isinstance(interval, int) else None, "after_start": False},
               "scheduled": label in listed and not plist.get("Disabled"), "running": True if pid.isdigit() else None,
               "last": last, "ended": last, "state": "unknown", "seconds": None, "exit": None, "result": None,
               "usual": None, "streak": None, "last_success": None, "reason": None,
               "next": calendar_next(calendar, now) if calendar is not None else (last + interval if last and isinstance(interval, int) else None)}
        if job["next"] and (job["next"] < now or (job["running"] and isinstance(interval, int))):
            # A job that writes its log only now and then: its last entry says nothing about the next run.
            job["next"] = None
        code = int(status) if isinstance(status, str) and status.lstrip("-").isdigit() else None
        if code is not None:
            # Negative: ended by a signal. Being told to stop (logout, unload) is not a failure; a crash is.
            failed = code > 0 or -code in CRASH_SIGNALS
            job["state"] = "failed" if failed else "ok" if last else "unknown"
            if failed:
                job["exit"] = code if code > 0 else CRASH_SIGNALS[-code]
                # The error log first; a log not written for a day before the other one is from an older run.
                for moment, log in written:
                    if last and moment >= last - 86400:
                        job["reason"] = failure_reason(log_lines(log))
                        if job["reason"]:
                            break
        jobs.append(job)
    return jobs[:MAX_JOBS]


def backup_json(path, limit):
    """Only the account owner's small regular files. Never follow a symlink or block on a FIFO."""
    try:
        with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o022:
                return {}
            data = stream.read(limit + 1)
            value = json.loads(data) if len(data) <= limit else None
            return value if isinstance(value, dict) else {}
    except (OSError, ValueError, RecursionError):
        return {}


def backup_receipt(row, job, now, max_age):
    """An old point can still be useful while the most recent check is failing."""
    def moment(key, upper):
        n = row.get(key)
        return n if type(n) in (int, float) and 0 < n <= upper else None

    checked = moment("checked", now + 300)
    ok = row.get("ok")
    if not checked or type(ok) is not bool:
        return {"status": "unknown"}
    point = moment("latest", checked + 300)
    verified = checked if ok and point else moment("verified", checked) if point else None
    if verified and point > verified + 300:
        verified = None
    result = {"checked": checked, "latest": point, "verified": verified}
    interval = (job.get("schedule") or {}).get("every")
    if job.get("scheduled") is False:
        status = "stopped"
    elif job.get("state") == "failed" or not ok:
        status = "failed"
    elif (type(interval) in (int, float) and interval > 0 and now - checked > interval * 2 + 900):
        status = "stale"
    elif job.get("state") != "ok" or not point:
        status = "unknown"
    else:
        status = "verified"
    if (status in ("failed", "verified") and type(max_age) in (int, float)
            and 0 < max_age <= 8760 and point and now - point > max_age * 3600):
        status = "overdue"
    result["status"] = status
    return {key: value for key, value in result.items() if value is not None}


def with_backup_checks(jobs, home=None, now=None):
    """Opt-in receipts on the machine being checked. Paths and receipt contents stay on it."""
    home = Path.home() if home is None else Path(home)
    now = time.time() if now is None else now
    config = backup_json(home / ".config/fleetlight/backup-checks.json", 32768)
    for job in jobs:
        entry = config.get(job["id"])
        if not isinstance(entry, dict) or entry.get("kind") not in ("provider", "copy", "source", "archive"):
            continue
        path, name = entry.get("file"), entry.get("name")
        if not isinstance(path, str) or not re.fullmatch(r"[a-zA-Z0-9_-]+/status/[a-zA-Z0-9_-]+\.json", path):
            continue
        if not isinstance(name, str) or not 0 < len(name.strip()) <= 80 or not name.isprintable():
            continue
        row = backup_json(home / ".local/share" / path, 8192)
        job["name"] = name.strip()
        job["backup"] = dict(kind=entry["kind"], **backup_receipt(row, job, now, entry.get("maxAgeHours")))
    return jobs


def scheduled_jobs(system):
    """Every scheduled job on this computer; None where there is no scheduler to ask."""
    try:
        if system == "Linux" and shutil.which("systemctl"):
            return with_backup_checks((systemd_jobs() + systemd_jobs(user=True))[:2 * MAX_JOBS])
        if system == "Darwin" and shutil.which("launchctl"):
            return with_backup_checks(launchd_jobs())
    except Exception:
        return None
    return None


def broadcast_address(name):
    try:
        import fcntl
        import socket
        import struct
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as handle:
            raw = fcntl.ioctl(handle.fileno(), 0x8919, struct.pack("256s", name.encode()[:15]))
        return socket.inet_ntoa(raw[20:24])
    except (OSError, ImportError, ValueError):
        return None


def network(system):
    """Default-route interface with its hardware address, which Wake-on-LAN needs once the computer is off."""
    hardware = r"(?:[0-9a-f]{2}:){5}[0-9a-f]{2}"
    if system == "Linux":
        routes = []
        for line in text("/proc/net/route").splitlines()[1:]:
            parts = line.split()
            if len(parts) > 6 and parts[1] == "00000000" and re.fullmatch(r"[A-Za-z0-9_.:-]{1,15}", parts[0]):
                routes.append((int(parts[6]) if parts[6].isdigit() else 0, parts[0]))
        for _, name in sorted(routes):
            address = text("/sys/class/net/" + name + "/address").strip().lower()
            if re.fullmatch(hardware, address) and address != "00:00:00:00:00:00":
                return {"interface": name, "mac": address, "broadcast": broadcast_address(name),
                        "wireless": os.path.isdir("/sys/class/net/" + name + "/wireless")}
        return None
    if system == "Darwin":
        match = re.search(r"interface:\s*(\w+)", command(["/sbin/route", "-n", "get", "default"]))
        names = ([match[1]] if match else []) + ["en0", "en1"]
        for name in names:
            # A VPN can own the default route; fall back to the built-in adapters, which do have an address.
            raw = command(["/sbin/ifconfig", name])
            address = re.search(r"ether (" + hardware + ")", raw)
            broadcast = re.search(r"broadcast (\d+\.\d+\.\d+\.\d+)", raw)
            if address and broadcast:
                return {"interface": name, "mac": address[1], "broadcast": broadcast[1], "wireless": None}
        return None
    return None


def tailscale(system):
    """Tailscale login state, so a node key that is about to expire is flagged before the computer drops off the tailnet."""
    candidates = [shutil.which("tailscale"), "/usr/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"]
    executable = next((path for path in candidates if path and os.path.exists(path)), None)
    if not executable:
        return None
    try:
        status = json.loads(command([executable, "status", "--self", "--peers=false", "--json"]))
    except ValueError:
        return None
    if not isinstance(status, dict):
        return None
    node = status.get("Self") if isinstance(status.get("Self"), dict) else {}
    expiry = node.get("KeyExpiry")
    # Tailscale reports the zero time when key expiry is disabled for the node.
    method = tailscale_method(system, executable)
    return {"backend_state": status.get("BackendState"), "version": str(status.get("Version") or "").split("-")[0] or None,
            "key_expiry": expiry if isinstance(expiry, str) and not expiry.startswith("0001") else None,
            "method": method, "candidate": package_candidate(method, "tailscale")}


def package_candidate(method, name):
    """The version the computer's package repository offers, read from its cached package lists without going
    online. Omarchy installs from its own frozen copy of the Arch repositories, so a release can be out
    upstream for days before this changes."""
    if method == "pacman":
        match = re.search(r"^Version\s*:\s*(\S+)", command(["pacman", "-Si", name]), re.M)
        return match[1].split(":")[-1].rsplit("-", 1)[0] if match else None
    if method == "apt":
        match = re.search(r"Candidate:\s*(\S+)", command(["apt-cache", "policy", name]))
        return match[1].split(":")[-1].rsplit("-", 1)[0] if match and match[1] != "(none)" else None
    return None


def tailscale_method(system, executable):
    """Where Tailscale's updates come from: the distribution's packages, the Mac App Store, or Tailscale itself."""
    if system == "Darwin":
        application = executable.split("/Contents/")[0] if "/Contents/" in executable else "/Applications/Tailscale.app"
        return "app-store" if os.path.isdir(application + "/Contents/_MASReceipt") else "standalone"
    resolved = os.path.realpath(executable)
    if shutil.which("pacman") and command(["pacman", "-Qqo", resolved]):
        return "pacman"
    if shutil.which("dpkg-query") and command(["dpkg-query", "-S", resolved]):
        return "apt"
    return "standalone"


# Omarchy 4.6 puts a folder of account dispatchers first on PATH: scripts named claude, codex and grok
# that choose the subscription account and then run the real program found further along. How a
# program is installed and updated is a question about that real program, so lookups skip the folder.
# The folder has moved between releases (~/.local/share, then ~/.local/state in 4.6.0rc3), so it is
# known by the end of its path, the way Omarchy's own scripts pick it out.
DISPATCHERS = "/omarchy/agent-accounts/bin"
PAST_DISPATCHERS = 'PATH=$(printf %s "$PATH" | tr ":" "\\n" | grep -vF ' + DISPATCHERS + ' | paste -sd: -); '


def which(name):
    """shutil.which, looking past Omarchy's account dispatchers."""
    folders = [part for part in os.environ.get("PATH", os.defpath).split(os.pathsep) if DISPATCHERS not in part]
    return shutil.which(name, path=os.pathsep.join(folders))


def codex_executable():
    shell = os.environ.get("SHELL", "/bin/sh")
    found = command([shell, "-ic", PAST_DISPATCHERS + "command -v codex"], timeout=3).splitlines()
    if found and os.path.isfile(found[-1]) and os.access(found[-1], os.X_OK):
        return found[-1]
    return which("codex")


def codex_version():
    paths = [str(Path.home() / suffix) for suffix in (
        ".local/bin", ".local/share/mise/shims", ".npm-global/bin")]
    paths += sorted(glob.glob(str(Path.home() / ".nvm/versions/node/*/bin")), reverse=True)
    paths += ["/opt/homebrew/bin", "/usr/local/bin"]
    original = os.environ.get("PATH", "")
    # Restored afterwards: a leaked ~/.local/bin made mise's claude wrapper run a stale native install.
    os.environ["PATH"] = os.pathsep.join(paths + [original])
    try:
        executable = codex_executable()
        if executable:
            result = command([executable, "--version"], timeout=5)
            match = re.search(r"codex(?:-cli)?\s+(\d+\.\d+\.\d+[^\s]*)", result)
            if match:
                return match[1]
    finally:
        os.environ["PATH"] = original
    return None


def claude_executable():
    """The `claude` a terminal would run: login shell first (mise wrappers), then the interactive one.

    The Mac mini adds ~/.local/bin to PATH only in .zshrc, so a login shell misses it; before 0.7.2 the
    Codex check's leaked PATH hid that. The native installer's link is the last resort.
    """
    shell = os.environ.get("SHELL", "/bin/sh")
    for flag in ("-lc", "-ic"):
        found = command([shell, flag, PAST_DISPATCHERS + "command -v claude"], timeout=3).splitlines()
        if found and os.path.isfile(found[-1]) and os.access(found[-1], os.X_OK):
            return found[-1]
    found = which("claude")
    if found:
        return found
    for path in (Path.home() / ".local/bin/claude", Path.home() / ".claude/local/claude"):
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return str(path)
    return None


def claude_version():
    executable = claude_executable()
    if not executable:
        return None
    match = re.search(r"(\d+\.\d+\.\d+)", command([executable, "--version"], timeout=5))
    return match[1] if match else None


def claude_installation():
    executable = claude_executable()
    if not executable:
        return {}
    resolved = os.path.realpath(executable)
    paths = executable + ":" + resolved
    method = "unknown"
    try:
        with open(executable, "rb") as stream:
            head = stream.read(500)
    except OSError:
        head = b""
    # Only text launcher scripts count: the native binary itself contains "mise ".
    launcher = head.decode("utf-8", errors="replace") if head.startswith(b"#!") else ""
    if "/mise/" in paths or "mise " in launcher:
        method = "mise"
    elif "/.local/share/claude/" in paths or "/.local/bin/claude" in paths:
        method = "native"
    elif "/node_modules/@anthropic-ai/claude-code/" in paths:
        method = "npm"
    return {"method": method}


# Command-line agents that are updated where they already exist, never installed.
#   mise:     the tool's name in mise
#   native:   where the tool's own installer keeps the program, under the home folder
#   shells:   which shell's answer to trust first. OpenCode's installer adds itself to PATH in the
#             interactive shell's file only, and a terminal is interactive
#   programs: where the program sits inside one of mise's release folders
#   needs:    processor features an x86 Linux computer must have. Google's agy stops with an illegal
#             instruction without pclmul (a 2008 Core i7 920 lacks it), and each try leaves a core dump
CLI_TOOLS = {
    "agy": {"mise": "antigravity-cli", "native": ".local/bin/agy", "shells": ("-lc", "-ic"),
            "programs": ("agy", "antigravity"), "needs": ("pclmulqdq",)},
    "opencode": {"mise": "opencode", "native": ".opencode/bin/opencode", "shells": ("-ic", "-lc"),
                 "programs": ("opencode", "bin/opencode", "node_modules/.bin/opencode")},
    # x.ai's installer links ~/.grok/bin/grok (and ~/.local/bin/grok) to the release in ~/.grok/downloads.
    "grok": {"mise": "grok", "native": ".grok/bin/grok", "shells": ("-lc", "-ic"), "programs": ("grok",)},
}
TOOL_VERSION = re.compile(r"\d+\.\d+\.\d+")


def shell_commands(names):
    """Where the login and the interactive shell find each command: {"-lc": {"agy": "/path"}, "-ic": {...}}.

    One shell start per kind answers for every name, so a further tool adds nothing to a check.
    """
    shell = os.environ.get("SHELL", "/bin/sh")
    script = "; ".join("echo FLEETLIGHT_PATH:%s=$(command -v %s 2>/dev/null | tail -n 1)" % (name, name) for name in names)
    found = {}
    for flag in ("-lc", "-ic"):
        found[flag] = {}
        for line in command([shell, flag, PAST_DISPATCHERS + script], timeout=4).splitlines():
            name, _, path = line.partition("FLEETLIGHT_PATH:")[2].partition("=")
            if name in names and path and os.path.isfile(path) and os.access(path, os.X_OK):
                found[flag][name] = path
    return found


def tool_executable(name, shells=None):
    """The program a terminal would run for one of CLI_TOOLS."""
    tool = CLI_TOOLS[name]
    shells = shell_commands([name]) if shells is None else shells
    for flag in tool["shells"]:
        if shells.get(flag, {}).get(name):
            return shells[flag][name]
    found = which(name)
    if found:
        return found
    path = Path.home() / tool["native"]
    return str(path) if os.path.isfile(path) and os.access(path, os.X_OK) else None


def tool_method(name, executable):
    resolved = os.path.realpath(executable)
    try:
        with open(executable, "rb") as stream:
            head = stream.read(500)
    except OSError:
        head = b""
    # Only text launcher scripts count: a program itself may contain the word.
    launcher = head.decode("utf-8", errors="replace") if head.startswith(b"#!") else ""
    if "/mise/" in executable + ":" + resolved or os.path.basename(resolved) == "mise" or "mise " in launcher:
        return "mise"
    if resolved == os.path.realpath(Path.home() / CLI_TOOLS[name]["native"]):
        return "native"
    if shutil.which("pacman") and command(["pacman", "-Qqo", resolved]):
        return "pacman"
    return "unknown"


def mise_tool_version(name, root=None):
    """Newest release of a tool that mise has downloaded, read from its folder.

    Omarchy lists these tools as lazy: running the shim of a release that is not there yet downloads
    it (100 MB for agy), so a status check must never run one.
    """
    tool = CLI_TOOLS[name]
    root = Path(root) if root else Path(os.environ.get("MISE_DATA_DIR") or Path.home() / ".local/share/mise") / "installs" / tool["mise"]
    found = []
    try:
        for entry in os.scandir(root):
            if TOOL_VERSION.fullmatch(entry.name) and not entry.is_symlink() and any(
                    os.access(os.path.join(entry.path, program), os.X_OK) for program in tool["programs"]):
                found.append(tuple(int(part) for part in entry.name.split(".")))
    except OSError:
        return None
    return ".".join(str(part) for part in max(found)) if found else None


def cpu_flags():
    """Features of an x86 Linux processor; empty where they cannot be read."""
    if platform.system() != "Linux" or platform.machine() not in ("x86_64", "AMD64"):
        return set()
    for line in text("/proc/cpuinfo").splitlines():
        if line.startswith("flags"):
            return set(line.partition(":")[2].split())
    return set()


def tool_status(name, shells=None):
    """Installed version and how it is kept: ("1.5.17", {"method": "native"}); (None, {}) without one."""
    needs = CLI_TOOLS[name].get("needs")
    flags = cpu_flags() if needs else set()
    if flags and not set(needs) <= flags:
        # Not run even where a copy exists: it would only crash.
        return None, {"unsupported": "processor"}
    executable = tool_executable(name, shells)
    if not executable:
        return None, {}
    method = tool_method(name, executable)
    if method == "mise":
        return mise_tool_version(name), {"method": method}
    match = TOOL_VERSION.search(command([executable, "--version"], timeout=5))
    return (match[0] if match else None), {"method": method}


def codex_installation():
    executable = codex_executable()
    if not executable:
        return {}
    resolved = os.path.realpath(executable)
    paths = executable + ":" + resolved
    method = "unknown"
    if "/.codex/packages/standalone/" in paths:
        method = "standalone"
    elif any(part in paths for part in ("/mise/shims/", "/mise/installs/codex/", "/mise/command-wrappers/")):
        method = "mise"
    elif "/node_modules/@openai/codex/" in paths:
        method = "npm"
    return {"method": method}


def desktop_app(system):
    result = {"version": None, "provider": None, "candidate": None, "status": "not detected"}
    if system == "Darwin":
        path = Path("/Applications/ChatGPT.app/Contents/Info.plist")
        try:
            with path.open("rb") as stream:
                data = plistlib.load(stream)
            if data.get("CFBundleIdentifier") == "com.openai.codex":
                result.update(version=data.get("CFBundleShortVersionString"), build=data.get("CFBundleVersion"),
                              writable=os.access("/Applications", os.W_OK), provider="macOS app", status="installed")
        except (OSError, ValueError, plistlib.InvalidFileException):
            pass
        return result
    if shutil.which("pacman"):
        installed = command(["pacman", "-Q", "openai-codex-desktop"]).split()
        if len(installed) == 2:
            version = installed[1].split(":")[-1].rsplit("-", 1)[0]
            try:
                data = json.loads(text("/usr/lib/chatgpt/resources/linux-package-metadata.json"))
            except ValueError:
                data = {}
            if data.get("version") == version and data.get("codexAppBrand") == "chatgpt":
                candidate = command(["pacman", "-Si", "openai-codex-desktop"])
                match = re.search(r"^Version\s*:\s*(\S+)", candidate, re.M)
                target = match[1] if match else None
                comparison = command(["vercmp", installed[1], target]) if target else ""
                status = "update available" if comparison and int(comparison) < 0 else "installed"
                if target and comparison and int(comparison) >= 0:
                    status = "current in cached repository"
                result.update(version=version, provider="pacman", candidate=target, status=status)
    elif shutil.which("dpkg-query"):
        installed = command(["dpkg-query", "-W", "-f=${Status}\t${Version}", "chatgpt"])
        if installed.startswith("install ok installed\t"):
            version = installed.split("\t")[-1]
            match = re.search(r"Candidate:\s*(\S+)", command(["apt-cache", "policy", "chatgpt"]))
            target = match[1] if match and match[1] != "(none)" else None
            newer = False
            if target:
                try:
                    newer = subprocess.run(["dpkg", "--compare-versions", version, "lt", target], timeout=2).returncode == 0
                except (OSError, subprocess.TimeoutExpired):
                    pass
            result.update(version=version, provider="APT", candidate=target,
                          status="update available" if newer else "installed")
    return result


def pacman_package(name):
    """Installed and repository versions of a pacman package, in the shape of desktop_app()."""
    result = {"version": None, "provider": None, "candidate": None, "status": "not detected"}
    if not shutil.which("pacman"):
        return result
    installed = command(["pacman", "-Q", name]).split()
    if len(installed) != 2:
        return result
    match = re.search(r"^Version\s*:\s*(\S+)", command(["pacman", "-Si", name]), re.M)
    target = match[1] if match else None
    comparison = command(["vercmp", installed[1], target]) if target else ""
    status = "installed"
    if comparison and int(comparison) < 0:
        status = "update available"
    elif target and comparison:
        status = "current in cached repository"
    result.update(version=installed[1].split(":")[-1].rsplit("-", 1)[0], provider="pacman",
                  candidate=target.split(":")[-1].rsplit("-", 1)[0] if target else None, status=status)
    return result


def grokbot(system, folders=None):
    """Grok Bot desktop agent: the grok-bot package of the Omarchy repository, or the app on a Mac."""
    if system == "Linux":
        return pacman_package("grok-bot")
    result = {"version": None, "provider": None, "candidate": None, "status": "not detected"}
    if system != "Darwin":
        return result
    for folder in folders or ("/Applications", Path.home() / "Applications"):
        try:
            with (Path(folder) / "Grok Bot.app/Contents/Info.plist").open("rb") as stream:
                data = plistlib.load(stream)
        except (OSError, ValueError, plistlib.InvalidFileException):
            continue
        version = data.get("CFBundleShortVersionString")
        # x.ai builds the app on Cursor's platform, which is where the identifier comes from.
        if data.get("CFBundleIdentifier") == "com.anysphere.sand" and isinstance(version, str):
            result.update(version=version, provider="macOS app", status="installed", writable=os.access(folder, os.W_OK),
                          path=str(Path(folder) / "Grok Bot.app"))
            break
    return result


def cpu_temperature(system, root="/sys"):
    """Hottest readable CPU sensor in Celsius; never substitute GPU/battery heat."""
    if system != "Linux":
        return None
    values = []
    def read_value(path):
        try:
            value = int(text(path).strip()) / 1000
            if -20 <= value <= 150:
                values.append(value)
        except ValueError:
            pass
    for device in Path(root, "class/hwmon").glob("hwmon*"):
        driver = text(device / "name").strip()
        if driver not in ("coretemp", "k10temp", "k8temp", "zenpower"):
            continue
        inputs = list(device.glob("temp*_input"))
        # AMD Tctl may include a control offset; prefer physical die readings.
        physical = [p for p in inputs if text(p.with_name(p.name.replace("_input", "_label"))).strip().startswith(("Tdie", "Tccd"))]
        for path in physical or inputs:
            read_value(path)
    if not values:
        for zone in Path(root, "class/thermal").glob("thermal_zone*"):
            if text(zone / "type").strip().lower() in ("x86_pkg_temp", "cpu-thermal", "cpu_thermal"):
                read_value(zone / "temp")
    return round(max(values), 1) if values else None


def fan_status(system, root="/sys"):
    """Fastest fan in RPM when exposed; otherwise the ACPI fan's on/off or level."""
    if system != "Linux":
        return None
    rpms = []
    paths = list(Path(root, "class/hwmon").glob("hwmon*/fan*_input"))
    paths += list(Path(root, "bus/platform/devices").glob("PNP0C0B:*/fan_speed_rpm"))
    for path in paths:
        try:
            value = int(text(path).strip())
        except ValueError:
            continue
        if 0 <= value < 30000:
            rpms.append(value)
    if rpms:
        return {"rpm": max(rpms)}
    levels = []
    for device in Path(root, "class/thermal").glob("cooling_device*"):
        if text(device / "type").strip().lower() != "fan":
            continue
        try:
            current, maximum = int(text(device / "cur_state").strip()), int(text(device / "max_state").strip())
        except ValueError:
            continue
        if maximum > 0:
            levels.append((current / maximum, maximum))
    if not levels:
        return None
    ratio, maximum = max(levels)
    return {"running": ratio > 0} if maximum == 1 else {"running": ratio > 0, "percent": round(100 * ratio)}


def collect_metrics(system=None):
    """Cheap live values; Linux uses kernel files and statvfs, without subprocesses."""
    system = system or platform.system()
    disk = shutil.disk_usage("/")
    uptime = None
    if system == "Linux":
        try:
            uptime = int(float(text("/proc/uptime").split()[0]))
        except (ValueError, IndexError):
            pass
    elif system == "Darwin":
        match = re.search(r"sec = (\d+)", command(["sysctl", "-n", "kern.boottime"]))
        if match:
            uptime = max(0, int(time.time()) - int(match[1]))
    return {"metrics_checked_at": time.time(), "uptime": uptime,
            "disk_percent": round(100 * disk.used / disk.total), "disk_free": disk.free, "disk_total": disk.total,
            **memory_info(system), "load": round(os.getloadavg()[0], 2),
            "cpu_percent": cpu_percent(system), "cpu_temperature": cpu_temperature(system), "fan": fan_status(system),
            "battery": battery_cached(system)}


SERVICE_SPEC = re.compile(r"(?:user:)?[A-Za-z0-9][A-Za-z0-9_.@-]{0,100}|port:[0-9]{1,5}|https?://[A-Za-z0-9._~:/?#\[\]@!$&'()*+;=%-]{1,300}")


def valid_service(spec):
    """Service entries: a systemd unit (a launchd label on macOS), user:<unit>, port:<number> or an http(s) URL."""
    if not isinstance(spec, str) or not SERVICE_SPEC.fullmatch(spec):
        return False
    return not spec.startswith("port:") or 1 <= int(spec[5:]) <= 65535


def systemd_state(unit, user=False):
    args = ["systemctl"] + (["--user"] if user else []) + ["show", unit, "--property=LoadState,ActiveState", "--no-pager"]
    if user and not os.environ.get("XDG_RUNTIME_DIR"):
        # SSH sessions without pam_systemd still reach the user manager through its runtime directory.
        os.environ["XDG_RUNTIME_DIR"] = "/run/user/" + str(os.getuid())
    raw = command(args)
    properties = dict(line.split("=", 1) for line in raw.splitlines() if "=" in line)
    if not properties:
        return "unknown"
    return "not installed" if properties.get("LoadState") == "not-found" else properties.get("ActiveState", "unknown")


def launchd_state(label):
    raw = command(["launchctl", "list", label])
    if not raw:
        return "not installed"
    if re.search(r'"PID"\s*=\s*\d+', raw):
        return "active"
    status = re.search(r'"LastExitStatus"\s*=\s*(-?\d+)', raw)
    return "inactive" if not status or status[1] == "0" else "failed (exit " + status[1] + ")"


def port_state(port):
    import socket
    for address in ("127.0.0.1", "::1"):
        try:
            with socket.create_connection((address, port), timeout=2):
                return "active"
        except OSError:
            continue
    return "not listening"


def url_state(url):
    import ssl
    import urllib.error
    import urllib.request
    request = urllib.request.Request(url, headers={"User-Agent": "Fleetlight"})
    try:
        # Services on the computer itself often use self-signed or tailnet-only certificates.
        with urllib.request.urlopen(request, timeout=5, context=ssl._create_unverified_context()) as response:
            code = response.status
    except urllib.error.HTTPError as error:
        code = error.code
    except (OSError, ValueError):
        return "unreachable"
    return "active" if code < 400 else "HTTP " + str(code)


def udacity_host(spec):
    """Only the configured toolkit health URL has queue semantics."""
    match = re.fullmatch(r"http://([A-Za-z0-9.-]+):8765/fleetlight-status", spec)
    return match[1] if match else None


def udacity_status(host):
    """Read the gateway's bounded public status, never the review dashboard or a redirect."""
    import http.client
    unavailable = ("stopped", "Status endpoint unavailable")
    connection = http.client.HTTPConnection(host, 8765, timeout=2)
    try:
        connection.request("GET", "/fleetlight-status")
        with connection.getresponse() as response:
            if response.status != 200:
                return unavailable
            body = response.read(4097)
            if len(body) > 4096:
                return unavailable
            data = json.loads(body)
    except (OSError, http.client.HTTPException, ValueError, RecursionError):
        return unavailable
    finally:
        connection.close()
    if not isinstance(data, dict) or not isinstance(data.get("stale", False), bool):
        return unavailable
    # A gateway can relay another machine's status. Never infer the server from its address.
    server = data.get("reviewServer")
    suffix = " · Mac mini" if server == "macmini" else " · AirSpiros" if server == "airspiros" else ""
    if data.get("stale"):
        return "degraded", "Status cache stale" + suffix
    if data.get("on") is False:
        return "active", "Queue off" + suffix
    if data.get("on") is True and isinstance(data.get("ok"), bool):
        if data["ok"]:
            return "active", "Queue on" + suffix
        return "degraded", "Queue on, needs attention" + suffix
    return unavailable


def service_state(system, spec, details=None):
    if not valid_service(spec):
        return "invalid"
    if spec.startswith("port:"):
        return port_state(int(spec[5:]))
    gateway = udacity_host(spec)
    if gateway:
        state, detail = udacity_status(gateway)
        if details is not None:
            details[spec] = detail
        return state
    if spec.startswith(("http://", "https://")):
        return url_state(spec)
    user = spec.startswith("user:")
    name = spec[5:] if user else spec
    if system == "Linux" and shutil.which("systemctl"):
        return systemd_state(name, user)
    if system == "Darwin" and not user and shutil.which("launchctl"):
        return launchd_state(name)
    return "unsupported"


def log_tail(path, size=262144):
    try:
        with open(path, "rb") as stream:
            stream.seek(0, os.SEEK_END)
            stream.seek(max(0, stream.tell() - size))
            return stream.read().decode("utf-8", errors="replace")
    except OSError:
        return ""


def package_events(system):
    """(time, change) pairs from the package manager's log, oldest first."""
    from datetime import datetime
    events = []
    if system != "Linux":
        return events
    pacman = re.compile(r"^\[([0-9T:+ -]+)\] \[ALPM\] (upgraded|installed|removed|downgraded) (\S+) \((.*)\)$")
    for line in log_tail("/var/log/pacman.log").splitlines():
        match = pacman.match(line)
        if not match:
            continue
        stamp = match[1]
        for layout in ("%Y-%m-%dT%H:%M:%S%z", "%Y-%m-%d %H:%M"):
            try:
                when = datetime.strptime(stamp, layout).timestamp()
                break
            except ValueError:
                when = None
        if when is not None:
            change = match[3] + " " + match[4] if match[2] in ("upgraded", "downgraded") else match[3] + " (" + match[2] + ")"
            events.append((when, change.replace(" -> ", " → ")))
    dpkg = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) (upgrade|install|remove) (\S+) (\S+) (\S+)$")
    for line in log_tail("/var/log/dpkg.log").splitlines():
        match = dpkg.match(line)
        if not match:
            continue
        try:
            when = datetime.strptime(match[1], "%Y-%m-%d %H:%M:%S").timestamp()
        except ValueError:
            continue
        name = match[3].split(":")[0]
        change = name + " " + match[4] + " → " + match[5] if match[2] == "upgrade" else name + " (" + match[2] + "ed)"
        events.append((when, change.replace("removeed", "removed")))
    return sorted(events)


def package_activity(system):
    """The latest package transaction: its time and changes, grouping events less than five minutes apart."""
    events = package_events(system)
    if not events:
        return None
    group = [events[-1]]
    for event in reversed(events[:-1]):
        if group[-1][0] - event[0] > 300:
            break
        group.append(event)
    changes = list(dict.fromkeys(change for _, change in reversed(group)))
    return {"at": events[-1][0], "changes": changes[:40], "count": len(changes)}


def boot_time(system):
    """Seconds since the epoch when the computer booted, or None."""
    if system == "Linux":
        match = re.search(r"^btime (\d+)", text("/proc/stat"), re.M)
        return int(match[1]) if match else None
    if system == "Darwin":
        match = re.search(r"sec = (\d+)", command(["sysctl", "-n", "kern.boottime"]))
        return int(match[1]) if match else None
    return None


def remote_terminals():
    """Interactive logins from another computer (`who` lines ending in "(host)"); scripted SSH has no terminal."""
    result = []
    for line in command(["who"]).splitlines():
        match = re.match(r"^(\S+)\s+(\S+)\s.*\(([^)]+)\)\s*$", line)
        if match and not match[3].startswith(":"):
            result.append({"user": match[1][:32], "tty": match[2][:16], "from": match[3][:64]})
    return result[:8]


def established_ports(system, ports):
    """Local listening ports from `ports` that have an established TCP connection, with the peer address."""
    found = {}
    if system == "Linux":
        for name in ("/proc/net/tcp", "/proc/net/tcp6"):
            for line in text(name).splitlines()[1:]:
                parts = line.split()
                if len(parts) < 4 or parts[3] != "01":
                    continue
                try:
                    port = int(parts[1].rsplit(":", 1)[1], 16)
                except (IndexError, ValueError):
                    continue
                if port in ports:
                    found.setdefault(port, hex_address(parts[2]))
    elif system == "Darwin":
        for line in command(["netstat", "-an", "-p", "tcp"]).splitlines():
            parts = line.split()
            if len(parts) >= 6 and parts[5] == "ESTABLISHED":
                local, peer = parts[3], parts[4]
                try:
                    port = int(local.rsplit(".", 1)[1])
                except (IndexError, ValueError):
                    continue
                if port in ports:
                    found.setdefault(port, peer.rsplit(".", 1)[0])
    return found


def hex_address(field):
    """Peer address from a /proc/net/tcp row (little-endian hex), as text."""
    import socket
    import struct
    try:
        raw = field.split(":")[0]
        if len(raw) == 8:
            return socket.inet_ntoa(struct.pack("<I", int(raw, 16)))
        packed = b"".join(struct.pack("<I", int(raw[i:i + 8], 16)) for i in range(0, 32, 8))
        address = socket.inet_ntop(socket.AF_INET6, packed)
        return address[7:] if address.startswith("::ffff:") else address
    except (ValueError, OSError, struct.error):
        return None


def sunshine_stream(system):
    """Whether a Moonlight client is streaming from Sunshine, from the last connect/disconnect line of its log."""
    if system != "Linux" or not running_programs({"sunshine"}):
        return None
    home = Path.home()
    logs = [home / ".config/sunshine/sunshine.log", home / ".var/app/dev.lizardbyte.app.Sunshine/config/sunshine/sunshine.log"]
    latest = None
    for path in logs:
        for line in log_tail(str(path), 131072).splitlines():
            match = re.match(r"^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\.\d+\]: Info: CLIENT (CONNECTED|DISCONNECTED)", line)
            if match:
                try:
                    when = time.mktime(time.strptime(match[1], "%Y-%m-%d %H:%M:%S"))
                except ValueError:
                    continue
                if latest is None or when >= latest[0]:
                    latest = (when, match[2])
    if latest is None:
        return {"streaming": False}
    return {"streaming": latest[1] == "CONNECTED", "since": latest[0]}


def hyprland_state():
    """Displays powered off by Hyprland's DPMS, read through hyprctl even from an SSH session."""
    base = "/run/user/" + str(os.getuid()) + "/hypr"
    sockets = sorted(glob.glob(base + "/*/.socket.sock"), key=lambda path: os.path.getmtime(path), reverse=True)
    if not sockets or not shutil.which("hyprctl"):
        return None
    signature = os.path.basename(os.path.dirname(sockets[0]))
    try:
        process = subprocess.run(["hyprctl", "-j", "monitors"], capture_output=True, text=True, timeout=3,
                                 env={**os.environ, "HYPRLAND_INSTANCE_SIGNATURE": signature})
        monitors = json.loads(process.stdout) if process.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired, ValueError):
        return None
    if not isinstance(monitors, list) or not monitors:
        return None
    return {"displays_off": all(isinstance(item, dict) and item.get("dpmsStatus") is False for item in monitors)}


def running_programs(names):
    found = set()
    for path in glob.glob("/proc/[0-9]*/comm"):
        name = text(path).strip()
        if name in names:
            found.add(name)
    return found


def presence(system):
    """Who is at the computer: a local desktop session, its lock and idle state, streams and remote sessions.

    Linux reads logind (idle time only where the desktop reports it; Hyprland does not), Hyprland DPMS,
    screen lockers, Sunshine's log and established VNC/RDP connections. macOS reads the console user,
    HID idle time and the screen lock flag. Scripted SSH sessions, like this check, are not counted.
    """
    result = {"desktop": None, "user": None, "locked": None, "idle_seconds": None, "displays_off": None,
              "stream": None, "remote_desktop": [], "remote_sessions": [], "terminals": remote_terminals()}
    if system == "Linux" and shutil.which("loginctl"):
        own = text("/proc/self/sessionid").strip()
        for line in command(["loginctl", "list-sessions", "--no-legend"]).splitlines():
            session = line.split()[0] if line.split() else ""
            if not re.fullmatch(r"[A-Za-z0-9_-]{1,32}", session) or session == own:
                continue
            raw = command(["loginctl", "show-session", session, "-p", "Name", "-p", "Type", "-p", "Class", "-p", "State",
                           "-p", "Remote", "-p", "IdleHint", "-p", "IdleSinceHint", "-p", "LockedHint", "-p", "Service", "-p", "Desktop"])
            fields = dict(item.split("=", 1) for item in raw.splitlines() if "=" in item)
            if fields.get("Class") != "user" or fields.get("Type") not in ("wayland", "x11", "mir") or fields.get("State") == "closing":
                continue
            if "xrdp" in fields.get("Service", ""):
                # xrdp keeps the session after the viewer disconnects; a live viewer shows up as a port 3389 connection.
                result["remote_sessions"].append({"kind": "RDP", "user": fields.get("Name")})
                continue
            if result["desktop"]:
                continue
            result.update(desktop=fields.get("Desktop") or fields.get("Type"), user=fields.get("Name"),
                          locked=fields.get("LockedHint") == "yes")
            since = fields.get("IdleSinceHint", "0")
            if fields.get("IdleHint") == "yes" and since.isdigit() and int(since):
                result["idle_seconds"] = max(0, int(time.time() - int(since) / 1e6))
        if result["desktop"]:
            if running_programs({"hyprlock", "swaylock", "gtklock", "i3lock", "xsecurelock"}):
                result["locked"] = True
            hypr = hyprland_state()
            if hypr:
                result["displays_off"] = hypr["displays_off"]
        result["stream"] = sunshine_stream(system)
    elif system == "Darwin":
        user = command(["stat", "-f", "%Su", "/dev/console"])
        if user and user != "root":
            result.update(desktop="macOS", user=user, locked=False)
            raw = command(["ioreg", "-n", "Root", "-d1", "-a"])
            try:
                users = plistlib.loads(raw.encode()).get("IOConsoleUsers") or []
            except (ValueError, plistlib.InvalidFileException, AttributeError):
                users = []
            for item in users:
                if isinstance(item, dict) and item.get("kCGSSessionOnConsoleKey"):
                    result["locked"] = bool(item.get("CGSSessionScreenIsLocked"))
        match = re.search(r'"HIDIdleTime" = (\d+)', command(["ioreg", "-c", "IOHIDSystem", "-d", "4"]))
        if match and result["desktop"]:
            result["idle_seconds"] = int(match[1]) // 10**9
    for port, peer in established_ports(system, {5900: "VNC", 3389: "RDP"}).items():
        result["remote_desktop"].append({"kind": "Screen Sharing" if system == "Darwin" and port == 5900 else
                                         {5900: "VNC", 3389: "RDP"}[port], "from": peer})
    return result


# Reasons macOS gives for a kill that say nothing about the computer's memory: the program went over a limit
# set for it alone (Spotlight's nightly indexers do, at 17-40 MB), or was idle, or files or disk space ran short.
JETSAM_OWN_LIMITS = {"per-process-limit", "highwater", "idle-exit", "long-idle-exit", "vnode-limit", "disk-space-shortage"}


def jetsam_shortage(report):
    """True when a macOS JetsamEvent report records a kill made because the computer was short of memory.

    A report without any readable reason counts too, so an unknown layout still alerts.
    """
    reasons = set(re.findall(r'"reason"\s*:\s*"([^"]*)"', report))
    return not reasons or bool(reasons - JETSAM_OWN_LIMITS)


def crash_causes(since):
    """What each crashed program was running and which unit it ran in, by process number, from the journal's
    own record of the crash. The list of crashes names only the program."""
    raw = command(["journalctl", "-q", "--no-pager", "-o", "json", "--since=@" + str(int(since)), "-n", "200",
                   "MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1",
                   "--output-fields=COREDUMP_PID,COREDUMP_CMDLINE,COREDUMP_UNIT,COREDUMP_USER_UNIT"], timeout=6) \
        if shutil.which("journalctl") else ""
    found = {}
    for line in raw.splitlines():
        try:
            entry = json.loads(line)
            pid = int(entry.get("COREDUMP_PID"))
        except (ValueError, TypeError, AttributeError):
            continue
        cause = {"command": entry.get("COREDUMP_CMDLINE"), "unit": entry.get("COREDUMP_USER_UNIT") or entry.get("COREDUMP_UNIT")}
        found[pid] = {key: value[:240] for key, value in cause.items() if isinstance(value, str) and value}
    return found


def mac_crash_time(header, report, modified):
    """Return the incident time, or None for a simulated or non-fatal Apple diagnostic.

    Both diagnostics and real crashes can have bug type 309. The flags live in the
    second JSON object of an IPS report. Older text reports may have only a JSON header.
    """
    from datetime import datetime
    try:
        body = json.loads(report)
    except (ValueError, RecursionError):
        body = None
    for source in (header, body):
        if isinstance(source, dict) and any(str(source.get(key)).lower() in ("1", "true")
                                            for key in ("isSimulated", "isNonFatal")):
            return None
    # macOS can touch an old report when rotating diagnostics. Do not announce it again.
    stamp = header.get("timestamp")
    if isinstance(stamp, str):
        for layout in ("%Y-%m-%d %H:%M:%S.%f %z", "%Y-%m-%d %H:%M:%S %z"):
            try:
                return datetime.strptime(stamp, layout).timestamp()
            except (ValueError, OverflowError, OSError):
                pass
    return modified


def crashes(system, since):
    """Programs that crashed since boot, newest first, with out-of-memory kills.

    Linux: systemd-coredump's list (the user's own and, with journal access, everyone's) and the kernel's
    oom_kill counter. macOS: crash reports (.ips bug type 309) and JetsamEvent reports in DiagnosticReports,
    counting only the kills made because memory ran short.
    """
    result = {"since": since, "items": [], "oom_kills": None}
    if not since:
        return result
    items = []
    if system == "Linux":
        match = re.search(r"^oom_kill (\d+)", text("/proc/vmstat"), re.M)
        result["oom_kills"] = int(match[1]) if match else None
        if shutil.which("coredumpctl"):
            raw = command(["coredumpctl", "--json=short", "--no-pager", "list", "--since=@" + str(int(since))], timeout=6)
            try:
                rows = json.loads(raw) if raw else []
            except ValueError:
                rows = []
            for row in rows if isinstance(rows, list) else []:
                if isinstance(row, dict) and isinstance(row.get("time"), (int, float)):
                    items.append({"at": row["time"] / 1e6, "name": os.path.basename(str(row.get("exe") or "?"))[:48],
                                  "signal": row.get("sig") if isinstance(row.get("sig"), int) else None,
                                  "pid": row.get("pid") if isinstance(row.get("pid"), int) else None})
            causes = crash_causes(since) if items else {}
            for item in items:
                item.update(causes.get(item.pop("pid"), {}))
    elif system == "Darwin":
        jetsam = 0
        for folder in (Path.home() / "Library/Logs/DiagnosticReports", Path("/Library/Logs/DiagnosticReports")):
            try:
                entries = list(os.scandir(folder))
            except OSError:
                continue
            for entry in entries:
                if not entry.name.endswith(".ips"):
                    continue
                try:
                    moment = entry.stat().st_mtime
                    if moment < since:
                        continue
                    with open(entry.path, errors="replace") as stream:
                        header = json.loads(stream.readline(4096))
                        kind = str(header.get("bug_type")) if isinstance(header, dict) else ""
                        report = stream.read(8 << 20) if kind in ("298", "309", "109") else ""
                except (OSError, ValueError):
                    continue
                if kind == "298":
                    jetsam += jetsam_shortage(report)
                elif kind in ("309", "109"):
                    moment = mac_crash_time(header, report, moment)
                    if moment is None or moment < since:
                        continue
                    items.append({"at": moment, "name": str(header.get("app_name") or entry.name.split("-")[0])[:48], "signal": None})
        result["oom_kills"] = jetsam
    items.sort(key=lambda item: -item["at"])
    result["count"] = len(items)
    result["items"] = items[:20]
    return result


def journal_errors(system):
    """Error-level journal messages this boot grouped by program; noisy on most computers, so shown, not alerted."""
    if system != "Linux" or not shutil.which("journalctl"):
        return None
    raw = command(["journalctl", "-b", "-p", "3", "-q", "--no-pager", "-n", "2000", "-o", "json",
                   "--output-fields=SYSLOG_IDENTIFIER,_COMM"], timeout=6)
    counts = {}
    total = 0
    for line in raw.splitlines():
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        name = str(entry.get("SYSLOG_IDENTIFIER") or entry.get("_COMM") or "?")[:40]
        counts[name] = counts.get(name, 0) + 1
        total += 1
    top = sorted(counts.items(), key=lambda item: -item[1])[:5]
    return {"count": total, "capped": total >= 2000, "top": [list(item) for item in top]}


IO_WAIT_SCAN_FROM = 10.0
CGROUPS = "/sys/fs/cgroup"
LOW_PRIORITY_NICE = 10


def cgroup_some(path):
    """Share of the last minute in which a task of this control group waited on the disk."""
    for line in text(path + "/io.pressure").splitlines():
        if line.startswith("some "):
            for item in line.split()[1:]:
                if item.startswith("avg60="):
                    try:
                        return float(item[6:])
                    except ValueError:
                        return 0.0
    return 0.0


def cgroup_low_priority(path):
    """True when the control group has processes and every one of them runs at low priority (nice 10 or more)."""
    seen = 0
    for directory, _, files in os.walk(path):
        if "cgroup.procs" not in files:
            continue
        for pid in text(directory + "/cgroup.procs").split()[:200]:
            fields = text("/proc/" + pid + "/stat").rpartition(")")[2].split()
            if len(fields) < 17:
                continue
            try:
                if int(fields[16]) < LOW_PRIORITY_NICE:
                    return False
            except ValueError:
                return False
            seen += 1
    return seen > 0


def cgroup_cpu(path):
    for line in text(path + "/cpu.stat").splitlines():
        if line.startswith("usage_usec "):
            try:
                return int(line.split()[1])
            except (IndexError, ValueError):
                return None
    return None


def io_waiting(root=CGROUPS, window=0.25):
    """Who is waiting on the disk: {"waiting": [{"unit", "some", "low_priority"}], "background": [unit, ...]}.

    The system-wide figure says tasks stalled, not whose. Each service, mount and login session has its own
    figure, so a scheduled copy held up by a slow disk can be told from everything on the computer being held
    up. "background" lists the low-priority units that used the processor while this looked, which is to say
    the jobs that are running now. Returns None where control groups are not laid out the systemd way.
    """
    if not os.path.isdir(root + "/system.slice"):
        return None
    paths = [path for pattern in ("/system.slice/*", "/user.slice/*", "/*") for path in glob.glob(root + pattern)
             if os.path.isdir(path) and os.path.basename(path) not in ("system.slice", "user.slice")]
    low = [path for path in paths if cgroup_low_priority(path)]
    before = {path: cgroup_cpu(path) for path in low}
    if low:
        time.sleep(window)
    background = [os.path.basename(path) for path in low
                  if before[path] is not None and (cgroup_cpu(path) or 0) > before[path]]
    waiting = []
    for path in paths:
        some = cgroup_some(path)
        if some >= 1.0:
            waiting.append({"unit": os.path.basename(path)[:80], "some": some, "low_priority": path in low})
    waiting.sort(key=lambda item: -item["some"])
    return {"waiting": waiting[:8], "background": [name[:80] for name in background[:5]]}


def only_time_machine_share(share):
    """Confirm a dedicated backup share is the only share in use. Keep all Samba details on the host."""
    enabled = command(["testparm", "-s", "--section-name=" + share, "--parameter-name=fruit:time machine"], timeout=2)
    if enabled.lower() != "yes":
        return False
    try:
        status = json.loads(command(["sudo", "-n", "/usr/bin/smbstatus", "--shares", "--json"], timeout=2))
    except ValueError:
        return False
    connections = status.get("tcons") if isinstance(status, dict) else None
    return (isinstance(connections, dict) and bool(connections)
            and all(isinstance(item, dict) and item.get("service") == share for item in connections.values()))


def pressure(system, time_machine_share=None):
    """Share of time tasks waited on CPU, memory or I/O (Linux PSI), as avg10/avg60/avg300 for "some" and "full".

    macOS has no PSI; it reports the kernel's memory pressure level (normal, warning, critical) instead.
    """
    if system == "Linux":
        result = {}
        for resource in ("cpu", "memory", "io"):
            values = {}
            for line in text("/proc/pressure/" + resource).splitlines():
                parts = line.split()
                if parts and parts[0] in ("some", "full"):
                    values[parts[0]] = {key: float(value) for key, value in
                                        (item.split("=", 1) for item in parts[1:4] if "=" in item)}
            if values:
                result[resource] = values
        io = result.get("io") or {}
        if (io.get("full") or {}).get("avg60", 0.0) >= IO_WAIT_SCAN_FROM:
            found = io_waiting()
            if found:
                io.update(found)
                # An idle backup connection cannot explain stalls elsewhere. Samba's own
                # one-minute wait must account for the host stall, allowing for sampling skew.
                if time_machine_share:
                    for item in io["waiting"]:
                        if (item["unit"] in ("smb.service", "smbd.service")
                                and item["some"] >= 0.9 * io["full"]["avg60"]
                                and only_time_machine_share(time_machine_share)):
                            item["time_machine"] = True
        return result or None
    if system == "Darwin":
        level = command(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"])
        return {"memory_level": {"1": "normal", "2": "warning", "4": "critical"}.get(level)} if level else None
    return None


def collect(services=(), time_machine_share=None):
    system = platform.system()
    # Measure CPU over a short quiet window before the slower version lookups run.
    window = 0.5
    before = process_times() if system == "Linux" else None
    cpu_percent(system)
    if system == "Linux":
        time.sleep(window)
    metrics = collect_metrics(system)
    processes = top_processes(system, before, window)
    service_states = {}
    service_details = {}
    for service in services:
        if valid_service(service):
            service_states[service] = service_state(system, service, service_details)
    distro = platform.mac_ver()[0] if system == "Darwin" else distribution_name(text("/etc/os-release"))
    manager = ("omarchy" if shutil.which("omarchy-update") and shutil.which("pacman")
               else next((name for name in ("pacman", "apt", "dnf") if shutil.which(name)), None))
    cli = codex_version()
    claude = claude_version()
    shells = shell_commands(list(CLI_TOOLS))
    tools = {}
    for name in CLI_TOOLS:
        tools[name], tools[name + "_installation"] = tool_status(name, shells)
    return {"schema": 1, "hostname": platform.node(), "os": system, "distribution": distro,
            "architecture": platform.machine(), "codex_installation": codex_installation(),
            "claude_installation": claude_installation(), **tools,
            "package_manager": manager,
            "boot_id": text("/proc/sys/kernel/random/boot_id").strip() if system == "Linux" else None,
            "kernel": platform.release(), "checked_at": time.time(), **metrics,
            "cpus": os.cpu_count() or 1, "services": service_states, "service_details": service_details,
            "disks": disks(system), "memory_filesystems": memory_filesystems(system), "processes": processes, "failed_units": failed_units(system),
            "scheduled_jobs": scheduled_jobs(system),
            "package_activity": package_activity(system),
            "presence": presence(system), "crashes": crashes(system, boot_time(system)),
            "journal_errors": journal_errors(system), "pressure": pressure(system, time_machine_share),
            "network": network(system), "tailscale": tailscale(system),
            "codex": cli, "claude": claude, "chatgpt": desktop_app(system), "grokbot": grokbot(system)}


if __name__ == "__main__":
    request = json.loads(sys.argv[1]) if len(sys.argv) > 1 else {}
    result = collect(request.get("services", []), request.get("time_machine_share"))
    result["nonce"] = request.get("nonce")
    print("FLEETLIGHT_V1=" + json.dumps(result, separators=(",", ":")))
