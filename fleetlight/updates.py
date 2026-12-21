"""Release checks and durable update orchestration for Linux and macOS."""
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys
import time
import urllib.request
import uuid
import xml.etree.ElementTree as ET

from . import net
from .config import validate
from .monitor import python_command, run_process
from .probe import CLI_TOOLS
from .update_job import APP_KINDS, CLI_KINDS, ERRORS, JOB_KINDS, KIND_NAMES, version, history_report, visible_installs

net.install()
ROOT = Path(__file__).parent
REGISTRY = "https://registry.npmjs.org/@openai/codex/latest"
# Claude Code's own updater and installer read this channel. npm's "latest" tag can trail it by days
# (the release sits under "next" meanwhile), so npm is only the fallback.
CLAUDE_RELEASE = "https://downloads.claude.ai/claude-code-releases/latest"
CLAUDE_REGISTRY = "https://registry.npmjs.org/@anthropic-ai/claude-code/latest"
APPCAST = "https://persistent.oaistatic.com/codex-app-prod/appcast.xml"
# Grok Bot is built on Cursor's update service; "sand" is its internal product name.
GROKBOT_RELEASE = "https://api2.cursor.sh/updates/api/download/stable/linux-x64/sand"
# Google publishes the Antigravity CLI (agy) here; mise and the program's own updater serve the same releases.
# The page address is read rather than the API, whose hourly allowance mise already shares.
AGY_RELEASE = "https://github.com/google-antigravity/antigravity-cli/releases/latest"
# OpenCode 2 ships as this npm package, which its own installer and upgrade command read too.
# (GitHub's "latest release" and the opencode-ai package are still OpenCode 1.)
OPENCODE_REGISTRY = "https://registry.npmjs.org/@opencode/cli/latest"
# x.ai's stable channel for the Grok CLI (Grok Build): plain text, read by its installer, its `grok update` and mise.
GROK_RELEASE = "https://x.ai/cli/stable"
# Tailscale's stable release, and the build Apple's store offers for the Macs that install it from there.
TAILSCALE_RELEASE = "https://pkgs.tailscale.com/stable/?mode=json"
TAILSCALE_APP_STORE = "https://itunes.apple.com/lookup?id=1475387142"


MAX_PARALLEL_UPDATES = 3


def restore_active_jobs(journal):
    """Recover concurrent jobs, including the previous single-job journal format."""
    jobs = journal.get("active_jobs")
    if jobs is None:
        legacy = journal.get("active_job")
        jobs = {legacy["id"]: legacy} if legacy else {}
    if not isinstance(jobs, dict) or len(jobs) > 32:
        raise ValueError("Invalid saved jobs")
    hosts = set()
    for ident, job in jobs.items():
        if not isinstance(job, dict) or not isinstance(ident, str) or not re.fullmatch(r"[a-f0-9]{32}", ident) or job.get("id") != ident:
            raise ValueError("Invalid saved job")
        validate({"version": 1, "hosts": [job["host"]]})
        host_id = job["host"]["id"]
        if host_id in hosts:
            raise ValueError("More than one saved installer for a computer")
        hosts.add(host_id)
    return jobs


def connection(host, command):
    validate({"version": 1, "hosts": [host]})
    if host.get("local"):
        return ["/bin/sh", "-c", command]
    return ["ssh", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=8",
            "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=2", "--", host["alias"], command]


def parse_appcast(raw):
    if len(raw) > 2_000_000:
        raise ValueError("Release feed is too large")
    item = ET.fromstring(raw).find("./channel/item")
    if item is None:
        raise ValueError("No release was found")
    fields = {element.tag.rsplit("}", 1)[-1]: element.text for element in item}
    release, build = fields.get("shortVersionString"), fields.get("version", "")
    enclosure = item.find("enclosure")
    url = enclosure.get("url", "") if enclosure is not None else ""
    if not version(release) or not build.isdigit() or not re.fullmatch(r"https://persistent\.oaistatic\.com/codex-app-prod/ChatGPT-darwin-arm64-[0-9.]+\.zip", url):
        raise ValueError("Invalid official application release")
    return {"version": release, "build": build}


def claude_release():
    """The Claude Code release its own updater offers, or npm's when that channel can't be read."""
    try:
        request = urllib.request.Request(CLAUDE_RELEASE, headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            text = response.read(100).decode("ascii").strip()
        if not version(text):
            raise ValueError("Invalid Claude CLI version")
        return {"version": text}
    except Exception:
        pass
    try:
        request = urllib.request.Request(CLAUDE_REGISTRY, headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.loads(response.read(1_000_000))
        if not version(data.get("version")):
            raise ValueError("Invalid Claude CLI version")
        return {"version": data["version"]}
    except Exception:
        return {"error": "Could not check the official Claude Code release"}


def releases():
    result = {}
    try:
        request = urllib.request.Request(REGISTRY, headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.loads(response.read(1_000_000))
        if not version(data.get("version")):
            raise ValueError("Invalid stable version")
        result["cli"] = {"version": data["version"]}
    except Exception:
        result["cli"] = {"error": "Could not check the official npm registry"}
    result["claude"] = claude_release()
    try:
        # The official appcast rejects Python's default HTTP user agent.
        code, raw, _ = run_process(["curl", "-fsSL", "--connect-timeout", "10", "--max-time", "20", APPCAST], 25)
        if code:
            raise ValueError("Feed unavailable")
        result["desktop"] = parse_appcast(raw)
    except Exception:
        result["desktop"] = {"error": "Could not check the official macOS appcast"}
    try:
        request = urllib.request.Request(GROKBOT_RELEASE, headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.loads(response.read(1_000_000))
        if not version(data.get("version")):
            raise ValueError("Invalid Grok Bot version")
        result["grokbot"] = {"version": data["version"]}
    except Exception:
        result["grokbot"] = {"error": "Could not check the official Grok Bot release"}
    try:
        request = urllib.request.Request(AGY_RELEASE, method="HEAD", headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            result["agy"] = {"version": parse_agy_release(response.geturl())}
    except Exception:
        result["agy"] = {"error": "Could not check the official Antigravity CLI release"}
    try:
        request = urllib.request.Request(OPENCODE_REGISTRY, headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.loads(response.read(1_000_000))
        if not version(data.get("version")):
            raise ValueError("Invalid OpenCode version")
        result["opencode"] = {"version": data["version"]}
    except Exception:
        result["opencode"] = {"error": "Could not check the official OpenCode release"}
    try:
        request = urllib.request.Request(GROK_RELEASE, headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            result["grok"] = {"version": parse_grok_release(response.read(100_000).decode("utf-8", errors="replace"))}
    except Exception:
        result["grok"] = {"error": "Could not check the official Grok CLI release"}
    try:
        request = urllib.request.Request(TAILSCALE_RELEASE, headers={"User-Agent": "Fleetlight/0.2"})
        with urllib.request.urlopen(request, timeout=20) as response:
            data = json.loads(response.read(4_000_000))
        latest = data.get("TarballsVersion") or data.get("Version")
        if not version(latest):
            raise ValueError("Invalid Tailscale version")
        result["tailscale"] = {"version": latest}
        try:
            request = urllib.request.Request(TAILSCALE_APP_STORE, headers={"User-Agent": "Fleetlight/0.2"})
            with urllib.request.urlopen(request, timeout=20) as response:
                listed = json.loads(response.read(1_000_000)).get("results") or [{}]
            if version(listed[0].get("version")):
                result["tailscale"]["app_store"] = listed[0]["version"]
        except Exception:
            pass
    except Exception:
        result["tailscale"] = {"error": "Could not check the official Tailscale release"}
    return result


def parse_grok_release(text):
    """Newest release in x.ai's stable list, which holds one version to a line."""
    found = [version(line.strip()) for line in str(text).splitlines()]
    newest = max((item for item in found if item), default=None)
    if not newest:
        raise ValueError("Invalid Grok CLI release")
    return ".".join(str(part) for part in newest)


def parse_agy_release(address):
    """Version from the address GitHub's "latest release" link lands on."""
    match = re.fullmatch(r"https://github\.com/google-antigravity/antigravity-cli/releases/tag/v?(\d+\.\d+\.\d+)", str(address))
    if not match:
        raise ValueError("Invalid Antigravity CLI release")
    return match[1]


def tool_plan(kind, snapshot, official):
    """A command-line agent (agy, opencode, grok) against its latest release. A missing one is offered as an update, which installs it."""
    name = KIND_NAMES[kind]
    info = snapshot.get(kind + "_installation") if isinstance(snapshot.get(kind + "_installation"), dict) else {}
    release = official.get(kind) or {}
    method = info.get("method")
    result = plan(snapshot.get(kind), release.get("version"), method, release.get("error", "Official " + name + " release"))
    if info.get("unsupported") == "processor":
        result.update(state="missing", detail=name + " cannot run on this computer's processor")
    elif result["state"] == "missing":
        # Also where mise lists the tool without having fetched it: the command is there, the program is not.
        result["detail"] = "Not installed"
        if version(release.get("version")):
            result.update(state="available", detail=name + " is not installed")
    elif result["state"] == "available" and method == "pacman":
        result.update(state="packaged", detail="Update available · installs with Linux packages")
    elif result["state"] == "available" and method not in ("native", "mise"):
        result.update(state="unsupported", detail="This installation method requires a manual update")
    if snapshot.get("status") != "online":
        result.update(state="offline", detail="Computer is offline")
    return result


def grokbot_plan(snapshot, official):
    """Installed Grok Bot against the official x.ai release.

    A Mac's app is installed by Fleetlight from that release. The Linux package arrives with the Linux
    packages, so there the plan notes whether Omarchy has packaged the release yet.
    """
    app = snapshot.get("grokbot") if isinstance(snapshot.get("grokbot"), dict) else {}
    release = official.get("grokbot") or {}
    installed, latest, candidate = app.get("version"), release.get("version"), app.get("candidate")
    mac = app.get("provider") == "macOS app"
    result = plan(installed, latest, app.get("provider"), release.get("error", "Official Grok Bot release"),
                  protected=mac and not app.get("writable", True))
    result["candidate"] = candidate
    result["packaged"] = bool(version(candidate) and version(latest) and version(candidate) >= version(latest))
    if result["state"] == "protected":
        result["detail"] = "This account cannot replace " + str(app.get("path") or "the application")
    elif result["state"] == "available" and not mac:
        if result["packaged"]:
            result["detail"] = "Update available · installs with Linux packages"
        else:
            result["detail"] = "Released by x.ai · Omarchy still packages " + (candidate or installed or "?")
    elif result["state"] == "missing":
        result["detail"] = "Not installed"
    if snapshot.get("status") != "online":
        result.update(state="offline", detail="Computer is offline")
    return result


def packages_name(snapshot):
    """Who a computer's Linux packages come from, for saying whose packages are behind."""
    return "Omarchy's packages" if snapshot.get("package_manager") == "omarchy" else "this computer's packages"


def tailscale_plan(snapshot, official):
    """Installed Tailscale against Tailscale's stable release. Fleetlight never installs it: it arrives with the
    Linux packages, from the Mac App Store, or by Tailscale's own updater, and the plan says which."""
    info = snapshot.get("tailscale") if isinstance(snapshot.get("tailscale"), dict) else {}
    release = official.get("tailscale") or {}
    method = info.get("method")
    result = plan(info.get("version"), release.get("version"), method, release.get("error", "Official Tailscale release"))
    if result["state"] == "missing":
        result["detail"] = "Not installed"
    elif result["state"] == "available" and method in ("pacman", "apt"):
        candidate = info.get("candidate")
        result.update(state="packaged", candidate=candidate, detail="Update available · installs with Linux packages")
        if version(candidate) and version(info.get("version")) and version(candidate) <= version(info.get("version")):
            result["detail"] = (str(release.get("version")) + " is released · " + packages_name(snapshot)
                                + " still offer " + str(candidate))
    elif result["state"] == "available" and method == "app-store":
        result.update(state="packaged", candidate=release.get("app_store"), detail="Update available · installs from the App Store")
    elif result["state"] == "available":
        result.update(state="waiting", detail=str(release.get("version")) + " is released · Tailscale installs its own updates")
    if snapshot.get("status") != "online":
        result.update(state="offline", detail="Computer is offline")
    return result


def plan(installed, latest, provider, detail="", build=None, installed_build=None, protected=False):
    status = "unknown"
    if version(installed) and version(latest):
        newer = (int(build) > int(installed_build)) if build and installed_build and str(installed_build).isdigit() else version(latest) > version(installed)
        status = "available" if newer else "current"
    elif not installed:
        status = "missing"
    if protected:
        status = "protected"
    return {"state": status, "installed": installed, "latest": latest, "provider": provider,
            "build": build, "installed_build": installed_build, "detail": detail, "checked_at": time.time()}


def parse_desktop_check(code, output, error=""):
    lines = output.splitlines()
    fields = dict(line.split(":", 1) for line in lines if ":" in line)
    installed = fields.get("INSTALLED_VERSION")
    latest = fields.get("AVAILABLE_VERSION")
    provider = fields.get("PROVIDER")
    modified = fields.get("INSTALLATION") == "modified"
    if code == 0 and "FLEETLIGHT_CODEX_APP_RELEASE_CHECK" in lines and fields.get("VERIFY") == "ok":
        result = plan(installed, latest, provider, "Local app repair detected; review it before updating" if modified else "Repository metadata refreshed", protected=modified)
        if not modified and version(installed) and version(latest):
            result["state"] = "available" if fields.get("UPDATE_AVAILABLE") == "1" else "current"
        return result
    from .update_job import ERRORS
    reason = fields.get("CHECK", "failed")
    detail = ERRORS.get(reason, "Update check failed. Check the connection and try again.")
    result = plan(installed, None, provider, detail, protected=modified or reason == "installation-invalid")
    if result["state"] == "missing" and reason != "missing":
        result["state"] = "unknown"
    return result


def check_host(host, snapshot, official, previous=None):
    info = snapshot.get("codex_installation", {})
    installed = snapshot.get("codex")
    cli = plan(installed, official.get("cli", {}).get("version"), info.get("method"), official.get("cli", {}).get("error", "Official stable release"))
    if cli["state"] == "available" and info.get("method") not in ("standalone", "npm", "mise"):
        cli.update(state="unsupported", detail="This installation method requires a manual update")
    if snapshot.get("status") != "online":
        cli.update(state="offline", detail="Computer is offline")
        return {"cli": cli, "desktop": {**cli, "installed": None, "latest": None},
                "claude": {**cli, "installed": snapshot.get("claude"), "latest": (official.get("claude") or {}).get("version")},
                **{kind: tool_plan(kind, snapshot, official) for kind in CLI_TOOLS},
                "grokbot": grokbot_plan(snapshot, official), "tailscale": tailscale_plan(snapshot, official)}
    app = snapshot.get("chatgpt", {})
    if snapshot.get("os") == "Darwin":
        release = official.get("desktop", {})
        desktop = plan(app.get("version"), release.get("version"), "macos-appcast", release.get("error", "Signed OpenAI application"), release.get("build"), app.get("build"))
        if snapshot.get("architecture") != "arm64":
            desktop.update(state="unsupported", detail="The current macOS app requires Apple Silicon")
        elif app.get("version") and not app.get("writable", False):
            desktop.update(state="protected", detail="This account cannot replace /Applications/ChatGPT.app")
    elif snapshot.get("os") == "Linux":
        try:
            script = (ROOT / "updaters/desktop_check.sh").read_text()
            code, output, error = run_process(connection(host, "/bin/sh -c " + shlex.quote(script)), timeout=180)
            desktop = parse_desktop_check(code, output, error)
        except (OSError, TimeoutError):
            desktop = plan(app.get("version"), None, app.get("provider"), "Repository check timed out or the SSH connection failed")
    else:
        desktop = plan(app.get("version"), None, None, "Unsupported operating system")
    claude_info = snapshot.get("claude_installation") or {}
    claude_release = official.get("claude") or {}
    claude = plan(snapshot.get("claude"), claude_release.get("version"), claude_info.get("method") or "native",
                  claude_release.get("error", "Official Claude Code release"))
    if claude["state"] == "missing" and version(claude_release.get("version")):
        claude.update(state="available", detail="Claude CLI is not installed")
    if claude["state"] == "available" and claude_info.get("method") not in (None, "", "native", "npm", "mise"):
        claude.update(state="unsupported", detail="This installation method requires a manual update")
    if snapshot.get("status") != "online":
        claude.update(state="offline", detail="Computer is offline")
    result = {"cli": cli, "desktop": desktop, "claude": claude, **{kind: tool_plan(kind, snapshot, official) for kind in CLI_TOOLS},
              "grokbot": grokbot_plan(snapshot, official), "tailscale": tailscale_plan(snapshot, official)}
    if snapshot.get("os") == "Linux":
        result.update(check_system(host))
    elif snapshot.get("os") == "Darwin":
        earlier = (previous or {}).get("macos") if isinstance(previous, dict) else None
        result["macos"] = earlier if macos_fresh(earlier) else check_macos(host)
    return result


def check_all(hosts, snapshots, callback, previous=None):
    official = releases()
    previous = previous if isinstance(previous, dict) else {}
    with ThreadPoolExecutor(max_workers=min(4, len(hosts) or 1)) as pool:
        pending = {pool.submit(check_host, host, snapshots.get(host["id"], {}), official, previous.get(host["id"])): host["id"]
                   for host in hosts}
        for future in as_completed(pending):
            ident = pending[future]
            try:
                value = future.result()
            except Exception:
                value = {kind: plan(None, None, None, "Update check failed") for kind in CLI_KINDS + APP_KINDS}
            callback(ident, value)


def collect_install_histories(hosts):
    result = {}
    wanted = [host for host in hosts if isinstance(host, dict)]
    if not wanted:
        return result
    with ThreadPoolExecutor(max_workers=min(4, len(wanted))) as pool:
        futures = {pool.submit(read_install_history, host): host["id"] for host in wanted}
        for future in as_completed(futures):
            try:
                records = future.result()
            except Exception:
                continue
            if isinstance(records, list):
                result[futures[future]] = records
    return result


def parse_install_history(output):
    marker = next((line.split("=", 1)[1] for line in str(output or "").splitlines() if line.startswith("FLEETLIGHT_HISTORY=")), None)
    try:
        data = json.loads(marker) if marker else []
    except (TypeError, ValueError):
        return []
    if not isinstance(data, list):
        return []
    records = []
    for item in data[:12]:
        if not isinstance(item, dict) or item.get("kind") not in JOB_KINDS:
            continue
        changes = [change.strip()[:200] for change in item.get("changes", []) if isinstance(change, str) and change.strip()]
        records.append({
            "id": item.get("id") if isinstance(item.get("id"), str) else "",
            "kind": item.get("kind"),
            "state": item.get("state") if item.get("state") in ("succeeded", "failed") else "failed",
            "phase": str(item.get("phase") or "")[:200],
            "started_at": item.get("started_at") if isinstance(item.get("started_at"), (int, float)) else None,
            "finished_at": item.get("finished_at") if isinstance(item.get("finished_at"), (int, float)) else None,
            "changes": changes[:80],
        })
    return records


def read_install_history(host):
    """Read finished Fleetlight installs stored on that computer. New computers need no extra setting."""
    validate({"version": 1, "hosts": [host]})
    if host.get("local"):
        return history_report()
    source = (ROOT / "update_job.py").read_text()
    try:
        code, output, _ = run_process(connection(host, python_command(source, "history")), timeout=30)
    except (OSError, TimeoutError):
        return []
    if code:
        return None
    return parse_install_history(output)


def job_request(host, request):
    source = (ROOT / "update_job.py").read_text()
    payload = dict(request)
    if request["operation"] == "start":
        payload["worker_source"] = source
    command = python_command(source)
    # The payload travels through stdin; no shell interpolation and no secrets in argv.
    try:
        result = subprocess.run(connection(host, command), input=json.dumps(payload), text=True,
                                capture_output=True, timeout=25)
    except (OSError, subprocess.TimeoutExpired):
        return {"id": request["id"], "state": "disconnected", "phase": "Connection lost; checking the existing job again"}
    marker = next((line[len("FLEETLIGHT_JOB="):] for line in result.stdout.splitlines() if line.startswith("FLEETLIGHT_JOB=")), None)
    try:
        parsed = json.loads(marker)
        if not isinstance(parsed, dict) or parsed.get("id") != request["id"]:
            raise ValueError("Bad receipt")
        return parsed
    except (TypeError, ValueError):
        return {"id": request["id"], "state": "disconnected", "phase": "No verified job receipt; checking the same job again"}


def start_job(host, kind, checked, ident=None):
    if kind not in JOB_KINDS or not version(checked.get("latest")):
        raise ValueError("A verified release check is required")
    if checked.get("state") not in ("available", "current"):
        raise ValueError("This installation is protected or unavailable")
    ident = ident or uuid.uuid4().hex
    if kind in ("system", "restart"):
        operation = "update" if kind == "system" else "reboot" if checked.get("manual") else "restart"
        script = python_command((ROOT / "system_ops.py").read_text(), operation)
    elif kind in CLI_TOOLS:
        # One script serves both; its first line says which tool this job is for.
        script = "tool=" + kind + "\n" + (ROOT / "updaters/cli_tool.sh").read_text()
    else:
        if kind == "grokbot" and checked.get("provider") != "macOS app":
            raise ValueError("Grok Bot on Linux is updated with the Linux packages")
        script = (ROOT / {"cli": "updaters/cli.sh", "desktop": "updaters/desktop.sh", "claude": "updaters/claude.sh",
                          "grokbot": "updaters/grokbot_mac.sh"}[kind]).read_text()
    return job_request(host, {"operation": "start", "id": ident, "kind": kind,
                              "target": checked["latest"], "build": checked.get("build") or "",
                              "script": script})


def job_status(host, ident):
    return job_request(host, {"operation": "status", "id": ident})


AUTO_UPDATE_KINDS = CLI_KINDS + APP_KINDS + ("system",)


def auto_target_key(host, kind, checked):
    ident = host["id"] if isinstance(host, dict) else host
    checked = checked if isinstance(checked, dict) else {}
    if kind == "system":
        # Versions keep a failed attempt from blocking the next release of the same package.
        releases = checked.get("changes") or checked.get("packages") or []
        token = ",".join(str(item) for item in releases) if isinstance(releases, list) else str(releases)
        return (ident, kind, token or str(checked.get("detail") or "system"))
    return (ident, kind, str(checked.get("latest") or ""), str(checked.get("build") or ""))


# Failures that usually pass on the next try: the network, a mirror or a bad download, not the installer.
# Delays after the 1st, 2nd and 3rd try; from then on once a day.
TRANSIENT_FAILURES = frozenset(ERRORS[code] for code in (
    "network-failed", "refresh-failed", "feed-failed", "download-failed", "package-corrupted"))
AUTO_RETRY_DELAYS = (1800, 7200, 21600, 86400)
# Anything else the installer reported is tried again too, only far less often: every failure that once sat
# on "needs attention" until Fleetlight was restarted turned out to pass on a later run.
AUTO_SLOW_RETRY_DELAYS = (21600, 86400)
# Only a person can fix these; running the job again changes nothing.
MANUAL_FAILURES = frozenset(ERRORS[code] for code in (
    "installation-invalid", "unsupported-installation", "unsupported-architecture", "unsupported-processor", "rollback-failed"))


def record_auto_result(attempted, retries, key, state, phase, now=None):
    """Remember a finished automatic job: a success is not repeated, a failure waits and is tried again,
    with the last delay repeating for as long as it keeps failing."""
    key = tuple(key)
    now = time.time() if now is None else now
    if state != "succeeded" and phase not in MANUAL_FAILURES:
        delays = AUTO_RETRY_DELAYS if state != "failed" or phase in TRANSIENT_FAILURES else AUTO_SLOW_RETRY_DELAYS
        tries = retries.get(key, {}).get("tries", 0)
        retries[key] = {"tries": tries + 1, "after": now + delays[min(tries, len(delays) - 1)]}
        return
    retries.pop(key, None)
    attempted.add(key)


def auto_skipped(attempted, retries, now=None):
    """Keys the automatic queue leaves alone right now."""
    now = time.time() if now is None else now
    return set(attempted) | {key for key, item in retries.items() if item.get("after", 0) > now}


def packages_changed_since_check(snapshots, checks, now=None, settle=120):
    """Hosts whose last package transaction (settled for `settle` seconds) came after their system update check,
    e.g. a manual omarchy-update, so the saved verdict is stale."""
    now = time.time() if now is None else now
    stale = []
    for ident, snapshot in snapshots.items():
        activity = snapshot.get("package_activity") if isinstance(snapshot, dict) else None
        at = activity.get("at") if isinstance(activity, dict) else None
        checked = (checks.get(ident) or {}).get("system") if isinstance(checks.get(ident), dict) else None
        if not isinstance(at, (int, float)) or not isinstance(checked, dict) or snapshot.get("status") != "online":
            continue
        if checked.get("checked_at", 0) < at <= now - settle:
            stale.append(ident)
    return stale


def next_auto_batch(hosts, snapshots, checks, attempted=(), now=None):
    """Next unattended command-line tool, application or Linux-package batch; never automatic restarts."""
    skipped = set(tuple(item) for item in attempted)
    for kind in AUTO_UPDATE_KINDS:
        pending, _ = batch_candidates(hosts, snapshots, checks, kind, now=now)
        pending = [item for item in pending if auto_target_key(item["host"], kind, item["checked"]) not in skipped]
        if pending:
            return kind, pending
    return None, []


def batch_candidates(hosts, snapshots, checks, kind, now=None):
    """Freeze only online, supported, fresh, available releases for review."""
    if kind not in JOB_KINDS:
        raise ValueError("Unknown application")
    now = time.time() if now is None else now
    eligible, skipped = [], []
    for host in hosts:
        checked = checks.get(host["id"], {}).get(kind, {})
        reason = checked.get("state", "not checked")
        if snapshots.get(host["id"], {}).get("status") != "online":
            reason = "offline"
        elif kind == "restart" and not snapshots.get(host["id"], {}).get("boot_id"):
            reason = "boot identity unavailable"
        elif now - checked.get("checked_at", 0) > 1800:
            reason = "check again"
        elif kind == "grokbot" and reason == "available" and checked.get("provider") != "macOS app":
            # Only a Mac's app has an installer of its own.
            reason = "updates with Linux packages"
        elif reason == "available" and version(checked.get("latest")):
            eligible.append({"host": dict(host), "checked": dict(checked)})
            continue
        skipped.append({"name": host["name"], "reason": reason})
    return eligible, skipped


# A restart takes a minute to begin and a few to come back; past this nobody is answering.
RESTART_RECEIPT_SECONDS = 600


def restart_unanswered(job, receipt, now=None):
    """A restart job with no receipt must not hold every other job and check back forever."""
    now = time.time() if now is None else now
    return (job.get("kind") == "restart" and receipt.get("state") == "disconnected"
            and now - job.get("started_at", now) > RESTART_RECEIPT_SECONDS)


def restart_superseded(checked, snapshot):
    """A restart request observed on an earlier boot is satisfied once the computer is online on a new one."""
    if not isinstance(checked, dict) or not isinstance(snapshot, dict):
        return False
    if checked.get("state") not in ("available", "unknown") or not checked.get("boot_id"):
        return False
    return snapshot.get("status") == "online" and bool(snapshot.get("boot_id")) and snapshot["boot_id"] != checked["boot_id"]


def restart_verified(boot_id, detail="Restart verified; computer is online"):
    return {"state": "current", "latest": "0.0.0", "checked_at": time.time(), "detail": detail, "boot_id": boot_id}


def relevant_job(last, checks):
    """Keep a failed job visible only while that update is still outstanding."""
    if not isinstance(last, dict):
        return None
    if last.get("state") == "succeeded":
        return last
    checked = checks.get(last.get("kind"), {}) if isinstance(checks, dict) else {}
    if checked.get("state") == "current":
        return None
    if last.get("kind") in CLI_KINDS + APP_KINDS and version(checked.get("installed")) and version(last.get("target")):
        if version(checked["installed"]) >= version(last["target"]):
            return None
    return last


# Software Update asks Apple's catalogue; once an hour is plenty, and a failed check is tried at the next round.
MACOS_RECHECK = 3600
MACOS_CHECK = """out=$(LC_ALL=C LANG=C /usr/sbin/softwareupdate --list 2>&1); code=$?
printf '%s\\nFLEETLIGHT_SOFTWARE_UPDATE_EXIT=%s\\n' "$out" "$code"
printf 'FLEETLIGHT_MACOS_AUTOMATIC=%s\\n' "$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null)"
"""


def macos_fresh(checked, now=None):
    """A saved macOS reading young enough to stand for this round."""
    now = time.time() if now is None else now
    return (isinstance(checked, dict) and checked.get("state") in ("current", "available")
            and isinstance(checked.get("checked_at"), (int, float)) and now - checked["checked_at"] < MACOS_RECHECK)


def parse_softwareupdate(output, now=None):
    """What `softwareupdate --list` offers: each update's title, version and whether it restarts the Mac."""
    now = time.time() if now is None else now
    lines = [line.strip() for line in str(output or "").splitlines()]
    fields = {line.split("=", 1)[0]: line.split("=", 1)[1] for line in lines if line.startswith("FLEETLIGHT_") and "=" in line}
    automatic = fields.get("FLEETLIGHT_MACOS_AUTOMATIC", "").strip() in ("1", "true", "YES")
    items = []
    for index, line in enumerate(lines):
        if not (line.startswith("* Label:") or line.startswith("- Label:")):
            continue
        label = line.split(":", 1)[1].strip()
        title, release, restart = label, None, False
        detail = lines[index + 1] if index + 1 < len(lines) else ""
        if detail.startswith("Title:"):
            parts = {}
            for part in detail.split(","):
                key, _, value = part.partition(":")
                if value.strip():
                    parts[key.strip().lower()] = value.strip()
            title = parts.get("title") or label
            release = parts.get("version")
            restart = parts.get("action", "").lower() in ("restart", "shut down")
        if label:
            items.append({"title": title[:120], "version": (release or "")[:40] or None, "restart": restart})
    if items:
        system = next((item for item in items if item["title"].lower().startswith("macos")), None)
        names = ", ".join(item["title"] for item in items[:3]) + (" and %d more" % (len(items) - 3) if len(items) > 3 else "")
        return {"state": "available", "checked_at": now, "items": items[:12], "automatic": automatic,
                "latest": system["version"] if system and version(system["version"]) else None,
                "restart": any(item["restart"] for item in items), "detail": names}
    if fields.get("FLEETLIGHT_SOFTWARE_UPDATE_EXIT") == "0" and "No new software available." in lines:
        return {"state": "current", "checked_at": now, "items": [], "automatic": automatic, "detail": "No updates available"}
    reason = next((line for line in reversed(lines) if line and not line.startswith("FLEETLIGHT_")), "")
    return {"state": "unknown", "checked_at": now, "automatic": automatic,
            "detail": "Software Update check failed" + (": " + reason[:160] if reason else "")}


def check_macos(host):
    """Ask the Mac's own Software Update what it would install. Fleetlight installs none of it."""
    try:
        _code, output, _error = run_process(connection(host, "/bin/sh -c " + shlex.quote(MACOS_CHECK)), timeout=180)
        return parse_softwareupdate(output)
    except TimeoutError:
        return {"state": "unknown", "checked_at": time.time(), "detail": "Software Update did not answer in time"}
    except (OSError, ValueError):
        return {"state": "unknown", "checked_at": time.time(), "detail": "Software Update check failed"}


def check_system(host):
    try:
        source = (ROOT / "system_ops.py").read_text()
        code, output, _ = run_process(connection(host, python_command(source, "check")), timeout=180)
        raw = next(line.split("=", 1)[1] for line in output.splitlines() if line.startswith("FLEETLIGHT_SYSTEM_CHECK="))
        value = json.loads(raw)
        if code or value.get("state") not in ("available", "current", "protected", "unknown", "unsupported"):
            raise ValueError("Invalid system check")
        system = {"state": value["state"], "latest": "0.0.0", "checked_at": time.time(),
                  "detail": value.get("detail", ""), "provider": value.get("manager"), "packages": value.get("packages", []),
                  "changes": [str(change)[:200] for change in value.get("changes") or [] if isinstance(change, str)][:200]}
        held = [{key: str(item.get(key) or "")[:200] for key in ("name", "change", "reason")}
                for item in value.get("held") or [] if isinstance(item, dict) and item.get("name")][:20]
        if held:
            system["held"] = held
        restart = value.get("restart", {})
        reboot = {"state": "available" if restart.get("required") is True else "unknown" if restart.get("required") is None else "current",
                  "latest": "0.0.0", "checked_at": time.time(), "detail": restart.get("reason", "Restart requirement unknown")}
        if restart.get("boot_id"):
            reboot["boot_id"] = str(restart["boot_id"])
        return {"system": system, "restart": reboot}
    except TimeoutError:
        return {kind: {"state": "unknown", "checked_at": time.time(),
                       "detail": "System package check timed out; check package-manager or network activity and retry"}
                for kind in ("system", "restart")}
    except (OSError, ValueError, StopIteration, TypeError):
        return {kind: {"state": "unknown", "checked_at": time.time(), "detail": "System check failed"} for kind in ("system", "restart")}
