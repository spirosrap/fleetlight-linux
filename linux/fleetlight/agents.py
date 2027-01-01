"""Local Codex, Cursor, Claude and Google AI remaining-quota checks. Never persist session tokens."""
from concurrent.futures import ThreadPoolExecutor
from calendar import monthrange
from datetime import datetime, timezone
import json
import os
import re
from pathlib import Path
import platform
import queue
import select
import shutil
import signal
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

from . import __version__
from . import net

net.install()


NAMES = ("codex", "cursor", "claude", "google")
# Google AI quota (Gemini, and the Claude and GPT models Antigravity also offers) as the Antigravity CLI
# reports it. Each check starts agy for a few seconds, so read it as rarely as Claude's.
GOOGLE_INTERVAL = 300
google_schedule = {"next": 0.0}
# The subscription's name ("Google AI Pro") as agy itself reports it when a session opens over the Agent
# Client Protocol. The tier rarely changes, so it is asked every six hours and the last name found is kept.
GOOGLE_TIER_INTERVAL = 6 * 3600
google_profile = {"at": 0.0, "plan": None}
SESSION_ID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
GOOGLE_WINDOWS = {"5h": 0, "daily": 1, "weekly": 2}
CURSOR_USAGE = "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage"
CURSOR_PLAN = "https://api2.cursor.sh/aiserver.v1.DashboardService/GetPlanInfo"
CLAUDE_USAGE = "https://api.anthropic.com/api/oauth/usage"
CLAUDE_PROFILE = "https://api.anthropic.com/api/oauth/profile"
# The credentials file keeps the tier from sign-in, so upgrades only show up in the live profile.
CLAUDE_PROFILE_INTERVAL = 300
claude_profile = {"at": 0.0, "plan": None, "renewal": None}
CODEX_SUBSCRIPTION = "https://chatgpt.com/backend-api/subscriptions?account_id="
# Codex reports every Pro tier as planType "pro"; the ChatGPT subscription product tells them apart.
CODEX_PRODUCTS = {"chatgptgoplan": "Go", "chatgptplusplan": "Plus $20", "chatgptprolite": "Pro $100",
                  "chatgptpro": "Pro $200", "chatgptpromax": "Pro Max"}
CODEX_PRODUCT_INTERVAL = 3600
codex_product = {"at": 0.0, "name": None, "renewal": None}
# The usage endpoint has a small per-account budget shared with every Claude Code
# session, so check it rarely and back off while it is rate limited.
CLAUDE_INTERVAL = 300
CLAUDE_MAX_BACKOFF = 1800
claude_schedule = {"next": 0.0, "delay": CLAUDE_INTERVAL}
CLAUDE_WINDOWS = (("five_hour", "5h"), ("seven_day", "weekly"),
                  ("seven_day_opus", "weekly Opus"), ("seven_day_sonnet", "weekly Sonnet"))


def remaining_percent(used):
    try:
        return max(0, min(100, round(100 - float(used))))
    except (TypeError, ValueError):
        return None


def until(timestamp):
    try:
        value = float(timestamp)
    except (TypeError, ValueError):
        return ""
    if value > 10_000_000_000:
        value /= 1000
    seconds = max(0, int(value - time.time()))
    days, rest = divmod(seconds, 86400)
    hours, rest = divmod(rest, 3600)
    minutes = rest // 60
    if days:
        return f"{days}d {hours}h"
    if hours:
        return f"{hours}h {minutes}m"
    return f"{minutes}m"


def epoch(timestamp):
    """Seconds since 1970 from a second or millisecond timestamp, or None."""
    try:
        value = float(timestamp)
    except (TypeError, ValueError):
        return None
    if value > 10_000_000_000:
        value /= 1000
    return value if value > 0 else None


def reset_day(timestamp):
    try:
        value = float(timestamp)
    except (TypeError, ValueError):
        return ""
    if value > 10_000_000_000:
        value /= 1000
    if value <= 0:
        return ""
    return time.strftime("%a %d %b %H:%M", time.localtime(value))


def agent_path():
    home = Path.home()
    parts = [str(home / suffix) for suffix in (".local/bin", ".local/share/mise/shims", ".npm-global/bin")]
    parts += ["/usr/share/omarchy/bin", "/opt/homebrew/bin", "/usr/local/bin", os.environ.get("PATH", "")]
    return os.pathsep.join(parts)


def which(name):
    return shutil.which(name, path=agent_path())


def environment():
    env = dict(os.environ)
    env["PATH"] = agent_path()
    return env


def unavailable(name, detail):
    return {"id": name, "name": name.title(), "state": "unavailable", "remaining_percent": None, "detail": detail}


def window_label(minutes):
    try:
        minutes = int(minutes)
    except (TypeError, ValueError):
        return "limit"
    if minutes == 10080:
        return "weekly"
    if minutes and minutes % 60 == 0:
        hours = minutes // 60
        return f"{hours}h" if hours != 24 else "daily"
    if minutes:
        return f"{minutes}m"
    return "limit"


def summarize_codex(limits):
    windows = []
    for key in ("primary", "secondary"):
        window = limits.get(key) or {}
        if not isinstance(window, dict) or window.get("usedPercent") is None:
            continue
        remaining = remaining_percent(window.get("usedPercent"))
        if remaining is None:
            continue
        label = window_label(window.get("windowDurationMins"))
        reset = until(window.get("resetsAt"))
        day = reset_day(window.get("resetsAt"))
        windows.append({"label": label, "remaining_percent": remaining, "reset": reset, "reset_day": day,
                        "reset_at": epoch(window.get("resetsAt"))})
    return windows


def format_codex_window(item):
    text = f"{item['remaining_percent']}% {item['label']}"
    if item.get("reset"):
        text += f" · {item['reset']}"
    if item.get("reset_day"):
        text += f" · {item['reset_day']}"
    return text


def rpc(process, ident, method, params=None, timeout=12):
    process.stdin.write((json.dumps({"id": ident, "method": method, "params": params or {}}) + "\n").encode())
    process.stdin.flush()
    deadline = time.time() + timeout
    while time.time() < deadline:
        line = read_line(process, deadline)
        if line is None:
            break
        if not line:
            continue
        try:
            message = json.loads(line)
        except ValueError:
            continue
        if message.get("id") != ident:
            continue
        if message.get("error"):
            raise ConnectionError(method)
        return message
    if process.poll() is not None:
        raise ConnectionError(method)
    raise TimeoutError(method)


def read_line(process, deadline):
    remaining = max(0, deadline - time.time())
    try:
        line = process._lines.get(timeout=remaining)
    except queue.Empty:
        return None
    return line


def read_codex_output(process):
    try:
        for raw in iter(process.stdout.readline, b""):
            process._lines.put(raw.decode(errors="replace").rstrip("\r\n"))
    finally:
        process._lines.put(None)


_codex_lock = threading.Lock()
_codex_process = None
_codex_request = 0


def stop_codex(process):
    if process is None:
        return
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except (OSError, ProcessLookupError, AttributeError):
        try:
            process.terminate()
        except OSError:
            pass
    try:
        process.wait(timeout=1)
    except Exception:
        try:
            process.kill()
        except OSError:
            pass


def start_codex():
    executable = which("codex")
    if not executable:
        raise FileNotFoundError("codex")
    process = subprocess.Popen(
        [executable, "-s", "read-only", "-a", "on-request", "app-server"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        env=environment(), start_new_session=True)
    process._lines = queue.Queue()
    threading.Thread(target=read_codex_output, args=(process,), daemon=True).start()
    rpc(process, 1, "initialize", {"clientInfo": {"name": "fleetlight", "version": __version__}}, timeout=15)
    process.stdin.write((json.dumps({"method": "initialized", "params": {}}) + "\n").encode())
    process.stdin.flush()
    return process


def codex_session():
    global _codex_process
    if _codex_process is not None and _codex_process.poll() is None:
        return _codex_process
    stop_codex(_codex_process)
    _codex_process = start_codex()
    return _codex_process


def reset_codex():
    global _codex_process
    stop_codex(_codex_process)
    _codex_process = None


def collect_codex():
    if not which("codex"):
        return unavailable("codex", "Codex CLI is not installed")
    with _codex_lock:
        for attempt in (1, 2):
            try:
                process = codex_session()
                global _codex_request
                _codex_request += 1
                account = ((rpc(process, _codex_request, "account/read", timeout=8).get("result") or {}).get("account") or {})
                _codex_request += 1
                limits = ((rpc(process, _codex_request, "account/rateLimits/read", timeout=8).get("result") or {}).get("rateLimits") or {})
                break
            except FileNotFoundError:
                return unavailable("codex", "Codex CLI is not installed")
            except (OSError, ConnectionError, TimeoutError, ValueError, TypeError, KeyError):
                reset_codex()
                if attempt == 2:
                    return unavailable("codex", "Codex disconnected before reporting quota")
        else:
            return unavailable("codex", "Codex disconnected before reporting quota")
    windows = summarize_codex(limits)
    if not windows:
        return unavailable("codex", "Codex did not report a quota window")
    tightest = min(windows, key=lambda item: item["remaining_percent"])
    parts = [format_codex_window(item) for item in windows]
    product, renewal = codex_plan()
    plan = product or limits.get("planType") or account.get("planType") or ""
    if not isinstance(plan, str):
        plan = ""
    return {"id": "codex", "name": "Codex", "state": "ok", "plan": plan,
            "remaining_percent": tightest["remaining_percent"],
            "detail": " · ".join(parts), "windows": windows, **({"renewal": renewal} if renewal else {})}


def codex_auth():
    base = os.environ.get("CODEX_HOME")
    try:
        payload = json.loads(((Path(base) if base else Path.home() / ".codex") / "auth.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    tokens = payload.get("tokens") if isinstance(payload, dict) else None
    if not isinstance(tokens, dict):
        return None
    token, account = tokens.get("access_token"), tokens.get("account_id")
    if not isinstance(token, str) or not token or not isinstance(account, str) or not account:
        return None
    return token, account


def codex_product_name(payload):
    entitlement = payload.get("entitlement") if isinstance(payload, dict) else None
    product = entitlement.get("subscription_plan") if isinstance(entitlement, dict) else None
    return CODEX_PRODUCTS.get(product) if isinstance(product, str) else None


def codex_renewal(payload):
    """When the ChatGPT subscription next bills, or ends if it was cancelled: {"at", "ends"} or None."""
    entitlement = payload.get("entitlement") if isinstance(payload, dict) else None
    if not isinstance(entitlement, dict):
        return None
    cancels = iso_timestamp(entitlement.get("cancels_at"))
    if cancels:
        return {"at": cancels, "ends": True}
    renews = iso_timestamp(entitlement.get("renews_at")) or iso_timestamp(payload.get("active_until"))
    return {"at": renews, "ends": False} if renews else None


def codex_plan():
    """ChatGPT product name such as "Pro $100" and the plan's renewal, looked up at most hourly."""
    now = time.time()
    if now - codex_product["at"] < CODEX_PRODUCT_INTERVAL:
        return codex_product["name"], codex_product["renewal"]
    auth = codex_auth()
    name = renewal = None
    if auth:
        token, account = auth
        request = urllib.request.Request(
            CODEX_SUBSCRIPTION + urllib.parse.quote(account), method="GET",
            headers={"Authorization": "Bearer " + token, "ChatGPT-Account-Id": account,
                     "User-Agent": "Fleetlight/" + __version__})
        try:
            with urllib.request.urlopen(request, timeout=12) as response:
                payload = json.loads(response.read().decode("utf-8", "replace"))
            name, renewal = codex_product_name(payload), codex_renewal(payload)
        except (urllib.error.URLError, TimeoutError, ValueError, OSError):
            name = renewal = None
    codex_product.update(at=now, name=name, renewal=renewal)
    return name, renewal


def cursor_state_db():
    system = platform.system()
    if system == "Darwin":
        return Path.home() / "Library" / "Application Support" / "Cursor" / "User" / "globalStorage" / "state.vscdb"
    if system == "Windows":
        return Path(os.environ.get("APPDATA", Path.home() / "AppData" / "Roaming")) / "Cursor" / "User" / "globalStorage" / "state.vscdb"
    base = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    return base / "Cursor" / "User" / "globalStorage" / "state.vscdb"


def cursor_token():
    path = cursor_state_db()
    if path.is_file():
        try:
            connection = sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)
            try:
                row = connection.execute(
                    "SELECT value FROM ItemTable WHERE key = ? LIMIT 1", ("cursorAuth/accessToken",)).fetchone()
            finally:
                connection.close()
            if row and isinstance(row[0], str) and row[0]:
                return row[0]
        except sqlite3.Error:
            pass
    for name in ("cursor-agent", "agent"):
        executable = which(name)
        if not executable:
            continue
        try:
            completed = subprocess.run(
                [executable, "status", "--format", "json"], capture_output=True, text=True,
                timeout=6, env=environment())
        except (OSError, subprocess.TimeoutExpired):
            continue
        try:
            payload = json.loads(completed.stdout)
        except ValueError:
            continue
        auth = payload.get("auth") if isinstance(payload, dict) else None
        token = auth.get("accessToken") if isinstance(auth, dict) else None
        if isinstance(token, str) and token:
            return token
    return None


CURSOR_PERIODS = {"weekly": "weekly", "daily": "daily", "monthly": "monthly", "hourly": "1h"}
CURSOR_DETAILS = {"weekly": "this week", "daily": "today", "monthly": "this month", "period": "this period"}


def cursor_window_label(plan):
    """The included-usage window Cursor's plan info names ("weekly", "daily", "5h"), or "period" when it names none."""
    info = plan.get("planInfo") if isinstance(plan, dict) else None
    if not isinstance(info, dict):
        return "period"
    minutes = info.get("includedUsageWindowMins")
    if minutes is not None:
        label = window_label(minutes)
        if label != "limit":
            return label
    period = info.get("includedUsagePeriod")
    if not isinstance(period, str):
        return "period"
    period = period.strip().lower().removeprefix("included_usage_period_")
    if period in CURSOR_PERIODS:
        return CURSOR_PERIODS[period]
    match = re.fullmatch(r"(\d+)[_ ]?(hour|hourly|h)", period)
    if match:
        return window_label(int(match.group(1)) * 60)
    match = re.fullmatch(r"(\d+)[_ ]?(day|days|daily|d)", period)
    if match:
        return window_label(int(match.group(1)) * 1440)
    return "period"


def cursor_window_reset(payload, plan=None):
    """When the included-usage window resets: the plan's reset time, else the usage payload's cycle end."""
    info = plan.get("planInfo") if isinstance(plan, dict) else None
    reset = info.get("includedUsageResetsAt") if isinstance(info, dict) else None
    if epoch(reset) is None:
        reset = payload.get("billingCycleEnd") if isinstance(payload, dict) else None
    return reset


def summarize_cursor(payload, plan=None):
    usage = payload.get("planUsage") if isinstance(payload, dict) else None
    if not isinstance(usage, dict):
        return None
    used = usage.get("totalPercentUsed")
    if used is None:
        used = usage.get("autoPercentUsed")
    remaining = remaining_percent(used)
    if remaining is None:
        return None
    label = cursor_window_label(plan)
    reset = until(cursor_window_reset(payload, plan))
    scope = CURSOR_DETAILS.get(label, f"in the {label} window")
    detail = f"{remaining}% remaining {scope}" + (f" · {reset}" if reset else "")
    return remaining, detail


# Since 12 October 2026 Cursor is sold as a tier of The X Subscription, one plan with Grok, Grok Bot and X. For an account
# on it ("isMerged") Cursor's plan info names only the tier and no price, so "Premium" alone read as the old X Premium.
X_SUBSCRIPTION_TIERS = ("Plus", "Premium", "Super", "Ultra")


def cursor_plan_name(payload):
    info = payload.get("planInfo") if isinstance(payload, dict) else None
    name = info.get("planName") if isinstance(info, dict) else None
    if not isinstance(name, str) or not name.strip():
        return None
    name = name.strip()
    price = info.get("price")
    price = price.split("/")[0].strip() if isinstance(price, str) else ""
    tier = next((tier for tier in X_SUBSCRIPTION_TIERS if tier.lower() == name.lower()), None)
    if tier and not price and payload.get("isMerged") is True:
        return "X Subscription " + tier
    return name + (" " + price if price else "")


def cursor_request(url, token):
    request = urllib.request.Request(
        url, data=b"{}", method="POST",
        headers={"Authorization": "Bearer " + token, "Content-Type": "application/json",
                 "Connect-Protocol-Version": "1", "User-Agent": "Fleetlight/" + __version__})
    with urllib.request.urlopen(request, timeout=12) as response:
        return json.loads(response.read().decode("utf-8", "replace"))


def cursor_renewal(payload):
    """The end of the Cursor billing cycle, when the plan renews: {"at", "ends"} or None."""
    info = payload.get("planInfo") if isinstance(payload, dict) else None
    at = epoch((info or {}).get("billingCycleEnd") if isinstance(info, dict) else None) or epoch(payload.get("billingCycleEnd") if isinstance(payload, dict) else None)
    return {"at": at, "ends": False} if at else None


def cursor_plan_payload(token):
    """Cursor's plan info payload, or None when it cannot be read."""
    try:
        payload = cursor_request(CURSOR_PLAN, token)
    except (urllib.error.URLError, TimeoutError, ValueError, OSError):
        return None
    return payload if isinstance(payload, dict) else None


def cursor_plan(token):
    """The plan name and renewal from Cursor's plan info, or (None, None)."""
    payload = cursor_plan_payload(token)
    if payload is None:
        return None, None
    return cursor_plan_name(payload), cursor_renewal(payload)


def collect_cursor():
    token = cursor_token()
    if not token:
        return unavailable("cursor", "Sign in to Cursor to read remaining quota")
    try:
        payload = cursor_request(CURSOR_USAGE, token)
    except (urllib.error.URLError, TimeoutError, ValueError, OSError):
        return unavailable("cursor", "Cursor usage could not be checked")
    plan_payload = cursor_plan_payload(token)
    summarized = summarize_cursor(payload, plan_payload)
    if not summarized:
        return unavailable("cursor", "Cursor did not report plan usage")
    remaining, detail = summarized
    label = cursor_window_label(plan_payload)
    reset = cursor_window_reset(payload, plan_payload)
    # A named window (weekly, daily, 5h) gets its weekday like Codex; a plain billing period keeps the countdown alone.
    result = {"id": "cursor", "name": "Cursor", "state": "ok", "remaining_percent": remaining, "detail": detail,
              "windows": [{"label": label, "remaining_percent": remaining, "reset": until(reset),
                           "reset_day": reset_day(reset) if label != "period" else "", "reset_at": epoch(reset)}]}
    plan = cursor_plan_name(plan_payload) if plan_payload else None
    if plan:
        result["plan"] = plan
    if plan and plan.startswith("X Subscription "):
        # On The X Subscription, Grok and Cursor draw on one weekly pool: the card is the subscription's, named
        # after Grok, though Cursor's sign-in is what reads it.
        result["name"] = "Grok"
        result["pool"] = "One weekly pool for Grok and Cursor on The X Subscription, read through Cursor's sign-in"
    renewal = (cursor_renewal(plan_payload) if plan_payload else None) or cursor_renewal(payload)
    if renewal:
        result["renewal"] = renewal
    return result


def claude_credentials_path():
    base = os.environ.get("CLAUDE_CONFIG_DIR")
    return (Path(base) if base else Path.home() / ".claude") / ".credentials.json"


def claude_credentials():
    try:
        payload = json.loads(claude_credentials_path().read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    oauth = payload.get("claudeAiOauth") if isinstance(payload, dict) else None
    if not isinstance(oauth, dict) or not isinstance(oauth.get("accessToken"), str) or not oauth["accessToken"]:
        return None
    return oauth


def claude_plan_name(subscription, tier):
    """Claude subscription as "Pro $20", "Max 5x $100" or "Max 20x $200"."""
    subscription = subscription.lower().removeprefix("claude_") if isinstance(subscription, str) else ""
    tier = tier.lower() if isinstance(tier, str) else ""
    if subscription == "free":
        return "Free"
    if "max_20x" in tier:
        return "Max 20x $200"
    if "max_5x" in tier:
        return "Max 5x $100"
    if subscription == "pro":
        return "Pro $20"
    return subscription.title()


def claude_profile_plan(payload):
    organization = payload.get("organization") if isinstance(payload, dict) else None
    if not isinstance(organization, dict):
        return None
    return claude_plan_name(organization.get("organization_type"), organization.get("rate_limit_tier")) or None


def next_monthly(start, now):
    """The first occurrence of start's day of the month (clamped to shorter months) after now."""
    year, month = start.year, start.month
    while True:
        candidate = start.replace(year=year, month=month, day=min(start.day, monthrange(year, month)[1]))
        if candidate.timestamp() > now:
            return candidate.timestamp()
        year, month = (year + 1, 1) if month == 12 else (year, month + 1)


def claude_renewal(payload, now=None):
    """An estimate of the next monthly billing date: the subscription's start day in the coming month.
    The profile reports when the subscription started and that it is active, not the billing day itself."""
    organization = payload.get("organization") if isinstance(payload, dict) else None
    if not isinstance(organization, dict) or organization.get("subscription_status") not in (None, "active"):
        return None
    started = iso_timestamp(organization.get("subscription_created_at"))
    if not started:
        return None
    now = time.time() if now is None else now
    start = datetime.fromtimestamp(started, tz=timezone.utc)
    return {"at": next_monthly(start, now), "ends": False, "estimated": True}


def claude_configured_renewal(billing_day, now=None):
    """The next renewal from a configured billing day of the month (clamped to shorter months), at local midnight."""
    if type(billing_day) is not int or not 1 <= billing_day <= 31:
        return None
    now = time.time() if now is None else now
    today = datetime.fromtimestamp(now)  # naive local time, so midnight follows the local clock across DST changes
    year, month = today.year, today.month
    while True:
        candidate = today.replace(year=year, month=month, day=min(billing_day, monthrange(year, month)[1]),
                                  hour=0, minute=0, second=0, microsecond=0)
        if candidate.timestamp() > now:
            return {"at": candidate.timestamp(), "ends": False}
        year, month = (year + 1, 1) if month == 12 else (year, month + 1)


def claude_account_profile(credentials):
    """The plan has its own endpoint and can change while usage is throttled."""
    now = time.time()
    same_login = claude_profile.get("token") == credentials["accessToken"]
    if not same_login or now - claude_profile.get("attempted_at", claude_profile["at"]) >= CLAUDE_PROFILE_INTERVAL:
        request = urllib.request.Request(
            CLAUDE_PROFILE, method="GET",
            headers={"Authorization": "Bearer " + credentials["accessToken"], "anthropic-beta": "oauth-2025-04-20",
                     "User-Agent": "Fleetlight/" + __version__})
        if not same_login or now - claude_profile["at"] >= 12 * 3600:
            claude_profile.update(at=0, plan=None, renewal=None, status=None)
        claude_profile.update(attempted_at=now, token=credentials["accessToken"])
        try:
            with urllib.request.urlopen(request, timeout=12) as response:
                payload = json.loads(response.read().decode("utf-8", "replace"))
            plan = claude_profile_plan(payload)
            if plan:
                organization = payload["organization"]
                claude_profile.update(at=now, plan=plan, renewal=claude_renewal(payload, now),
                                     status=organization.get("subscription_status"))
        except (urllib.error.URLError, TimeoutError, ValueError, OSError):
            pass
    return claude_profile


def iso_timestamp(value):
    if not isinstance(value, str) or not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def summarize_claude(payload):
    windows = []
    if not isinstance(payload, dict):
        return windows
    for key, label in CLAUDE_WINDOWS:
        window = payload.get(key)
        if not isinstance(window, dict):
            continue
        remaining = remaining_percent(window.get("utilization"))
        if remaining is None:
            continue
        windows.append(claude_window(label, remaining, window.get("resets_at")))
    # Models with their own weekly budget (Fable, for example) are only reported
    # as scoped entries of the "limits" list, not as top-level windows.
    labels = {item["label"] for item in windows}
    for limit in payload.get("limits") or []:
        label = claude_scoped_label(limit)
        if label is None or label in labels:
            continue
        remaining = remaining_percent(limit.get("percent"))
        if remaining is None:
            continue
        labels.add(label)
        windows.append(claude_window(label, remaining, limit.get("resets_at")))
    return windows


def claude_window(label, remaining, resets_at):
    reset = iso_timestamp(resets_at)
    return {"label": label, "remaining_percent": remaining, "reset_at": reset,
            "reset": until(reset) if reset else "", "reset_day": reset_day(reset) if reset else ""}


def claude_scoped_label(limit):
    """"weekly Fable" for a limit scoped to one model, None for the shared ones."""
    if not isinstance(limit, dict) or limit.get("kind") != "weekly_scoped":
        return None
    scope = limit.get("scope")
    model = scope.get("model") if isinstance(scope, dict) else None
    name = model.get("display_name") if isinstance(model, dict) else None
    if not isinstance(name, str) or not name.strip():
        return None
    return "weekly " + name.strip()


def collect_claude(billing_day=None):
    credentials = claude_credentials()
    if not credentials:
        return unavailable("claude", "Sign in to Claude Code to read remaining quota")
    expires = credentials.get("expiresAt")
    if isinstance(expires, (int, float)) and expires / 1000 < time.time():
        return unavailable("claude", "Open Claude Code to refresh its sign-in")
    profile = claude_account_profile(credentials)
    result = claude_usage(credentials)
    if profile["plan"]:
        result.update(plan=profile["plan"], plan_checked_at=profile["at"])
        if profile.get("status"):
            result["subscription_status"] = profile["status"]
    elif result["state"] == "ok":
        result["plan"] = claude_plan_name(credentials.get("subscriptionType"), credentials.get("rateLimitTier"))
    if result.get("plan") != "Free" and profile.get("status") in (None, "active"):
        renewal = claude_configured_renewal(billing_day) or profile["renewal"]
        if renewal:
            result["renewal"] = renewal
    return result


def claude_usage(credentials):
    request = urllib.request.Request(
        CLAUDE_USAGE, method="GET",
        headers={"Authorization": "Bearer " + credentials["accessToken"], "anthropic-beta": "oauth-2025-04-20",
                 "User-Agent": "Fleetlight/" + __version__})
    try:
        with urllib.request.urlopen(request, timeout=12) as response:
            payload = json.loads(response.read().decode("utf-8", "replace"))
    except urllib.error.HTTPError as error:
        if error.code in (401, 403):
            return unavailable("claude", "Open Claude Code to refresh its sign-in")
        if error.code == 429:
            return dict(unavailable("claude", "Claude usage is rate limited"), rate_limited=True)
        return unavailable("claude", "Claude usage could not be checked")
    except (urllib.error.URLError, TimeoutError, ValueError, OSError):
        return unavailable("claude", "Claude usage could not be checked")
    windows = summarize_claude(payload)
    if not windows:
        return unavailable("claude", "Claude did not report a quota window")
    tightest = min(windows, key=lambda item: item["remaining_percent"])
    return {"id": "claude", "name": "Claude", "state": "ok", "remaining_percent": tightest["remaining_percent"],
            "detail": " · ".join(format_codex_window(item) for item in windows), "windows": windows}


def google_group_name(name):
    """"Claude and GPT models" as "Claude/GPT", a short name with no spaces so it can follow a window label."""
    words = [word for word in str(name or "").split() if word.lower() != "models"]
    return "/".join(" ".join(words).split(" and ")).replace(" ", "-") or "other"


def summarize_google(payload):
    """Windows from `agy usage --json`: the Gemini group's as "5h" and "weekly", every other group's
    as "5h Claude/GPT", so the card folds them into the same rows."""
    data = payload.get("command", {}).get("data") if isinstance(payload, dict) and isinstance(payload.get("command"), dict) else None
    groups = [group for group in (data or {}).get("groups") or [] if isinstance(group, dict)]
    if not groups:
        return []
    primary = next((group for group in groups if str(group.get("name", "")).lower().startswith("gemini")), groups[0])
    windows = []
    for group in [primary] + [group for group in groups if group is not primary]:
        suffix = "" if group is primary else " " + google_group_name(group.get("name"))
        buckets = [bucket for bucket in group.get("buckets") or [] if isinstance(bucket, dict)]
        for bucket in sorted(buckets, key=lambda item: GOOGLE_WINDOWS.get(str(item.get("window")), 9)):
            try:
                remaining = max(0, min(100, round(float(bucket.get("remaining_fraction")) * 100)))
            except (TypeError, ValueError):
                continue
            label = str(bucket.get("window") or "limit") + suffix
            reset = iso_timestamp(bucket.get("reset_time"))
            # A window nothing has used yet has not started; agy gives it the epoch as its reset.
            reset = reset if reset and reset > 86400 else None
            windows.append(claude_window(label, remaining, None) if reset is None else
                           {"label": label, "remaining_percent": remaining, "reset_at": reset,
                            "reset": until(reset), "reset_day": reset_day(reset)})
    return windows


class AcpClient:
    """Requests to an Agent Client Protocol server on a process's standard input and output."""

    def __init__(self, process):
        self.process, self.buffer = process, b""

    def line(self, deadline):
        while b"\n" not in self.buffer:
            remaining = deadline - time.time()
            if remaining <= 0 or not select.select([self.process.stdout], [], [], remaining)[0]:
                raise TimeoutError("agy acp")
            chunk = os.read(self.process.stdout.fileno(), 65536)
            if not chunk:
                raise ConnectionError("agy acp")
            self.buffer += chunk
        line, self.buffer = self.buffer.split(b"\n", 1)
        return line

    def request(self, ident, method, params, deadline):
        self.process.stdin.write((json.dumps({"jsonrpc": "2.0", "id": ident, "method": method, "params": params}) + "\n").encode())
        self.process.stdin.flush()
        while True:
            try:
                message = json.loads(self.line(deadline))
            except ValueError:
                continue
            if isinstance(message, dict) and message.get("id") == ident:
                if message.get("error"):
                    raise ConnectionError(method)
                return message.get("result") if isinstance(message.get("result"), dict) else {}


def agy_tier(agy):
    """The Google AI tier agy reports when a session opens, or None. agy keeps every session it opens, so the
    one opened here, which never gets a prompt, is deleted again with agy's own command, by its exact id."""
    session, tier = None, None
    with tempfile.TemporaryDirectory(prefix="fleetlight-agy-") as folder:
        try:
            process = subprocess.Popen([agy, "--log-file", os.devnull, "acp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                       stderr=subprocess.DEVNULL, env=environment(), cwd=folder, bufsize=0)
        except OSError:
            return None
        try:
            client, deadline = AcpClient(process), time.time() + 40
            client.request(1, "initialize", {"protocolVersion": 1, "clientCapabilities": {}}, deadline)
            result = client.request(2, "session/new", {"cwd": folder, "mcpServers": []}, deadline)
            session = result.get("sessionId")
            meta = result.get("_meta") if isinstance(result.get("_meta"), dict) else {}
            tier = (meta.get("antigravity") or {}).get("tier") if isinstance(meta.get("antigravity"), dict) else None
            if isinstance(session, str):
                try:
                    client.request(3, "session/close", {"sessionId": session}, time.time() + 5)
                except (TimeoutError, ConnectionError, OSError):
                    pass
        except (TimeoutError, ConnectionError, OSError, ValueError):
            pass
        finally:
            process.kill()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
            if isinstance(session, str) and SESSION_ID.fullmatch(session):
                try:
                    subprocess.run([agy, "--log-file", os.devnull, "conversations", "clean", "--yes", session],
                                   capture_output=True, timeout=30, env=environment(), stdin=subprocess.DEVNULL)
                except (OSError, subprocess.SubprocessError):
                    pass
    name = tier.get("name") if isinstance(tier, dict) else None
    return name.strip() if isinstance(name, str) and name.strip() else None


def google_plan(agy):
    now = time.time()
    if now - google_profile["at"] >= GOOGLE_TIER_INTERVAL:
        google_profile["at"] = now
        plan = agy_tier(agy)
        if plan:
            google_profile["plan"] = plan
    return google_profile["plan"]


def collect_google(billing_day=None):
    agy = which("agy")
    if not agy:
        return unavailable("google", "Install the Antigravity CLI (agy) and sign in to read Google AI quota") | {"name": "Google AI"}
    try:
        # agy writes a log file per run; this check sends it nowhere, so the user's own session logs are kept.
        completed = subprocess.run([agy, "--log-file", os.devnull, "usage", "--json"], capture_output=True, text=True,
                                   timeout=40, env=environment(), stdin=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        return unavailable("google", "Google AI usage could not be checked") | {"name": "Google AI"}
    try:
        payload = json.loads(completed.stdout)
    except ValueError:
        payload = None
    windows = summarize_google(payload) if isinstance(payload, dict) and payload.get("status") == "SUCCESS" else []
    if not windows:
        text = (completed.stdout + completed.stderr).lower()
        detail = ("Sign in to the Antigravity CLI (agy) to read Google AI quota"
                  if any(word in text for word in ("sign in", "signed in", "log in", "login", "auth")) else
                  "Google AI usage could not be checked")
        return unavailable("google", detail) | {"name": "Google AI"}
    tightest = min(windows, key=lambda item: item["remaining_percent"])
    result = {"id": "google", "name": "Google AI", "state": "ok", "remaining_percent": tightest["remaining_percent"],
              "detail": " · ".join(format_codex_window(item) for item in windows), "windows": windows}
    plan = google_plan(agy)
    if plan:
        result["plan"] = plan
    # Neither agy nor any Google service Fleetlight reads reports the renewal, so it comes from Settings.
    renewal = claude_configured_renewal(billing_day)
    if renewal:
        result["renewal"] = renewal
    return result


COLLECTORS = {"codex": collect_codex, "cursor": collect_cursor, "claude": collect_claude,
              "google": collect_google}


def schedule_claude(item, now):
    """Next Claude usage check: every CLAUDE_INTERVAL, doubling while rate limited."""
    if isinstance(item, dict) and item.get("rate_limited"):
        delay = min(claude_schedule["delay"] * 2, CLAUDE_MAX_BACKOFF)
        item["detail"] += f" · retrying in {round(delay / 60)} min"
    else:
        delay = CLAUDE_INTERVAL
    claude_schedule.update(next=now + delay, delay=delay)


def collect(wanted=None, claude_billing_day=None, google_billing_day=None):
    now = time.time()
    names = [name for name in NAMES if name in (wanted or NAMES)
             and (name != "claude" or now >= claude_schedule["next"])
             and (name != "google" or now >= google_schedule["next"])]
    result = {}
    if not names:
        return result
    with ThreadPoolExecutor(max_workers=len(names)) as pool:
        billing_days = {"claude": claude_billing_day, "google": google_billing_day}
        futures = {name: pool.submit(COLLECTORS[name], **({"billing_day": billing_days[name]} if billing_days.get(name) else {}))
                   for name in names}
        for name, future in futures.items():
            try:
                result[name] = future.result()
            except Exception:
                result[name] = unavailable(name, "Quota check failed")
    if "claude" in result:
        schedule_claude(result["claude"], now)
    if "google" in result:
        google_schedule["next"] = now + GOOGLE_INTERVAL
    return result


def demo_usage():
    now = time.time()

    def window(label, remaining, hours, day=True):
        reset = now + hours * 3600
        return {"label": label, "remaining_percent": remaining, "reset": until(reset),
                "reset_day": reset_day(reset) if day else "", "reset_at": reset}

    result = {}
    for name, plan, windows in (
            ("codex", "Pro $200", [window("weekly", 64, 84)]),
            ("cursor", "Pro $20", [window("period", 41, 292, day=False)]),
            ("claude", "Max 5x $100", [window("5h", 72, 2.2), window("weekly", 90, 121)]),
            ("google", "Google AI Pro", [window("5h", 83, 3.1), window("5h Claude/GPT", 100, 3.1),
                            window("weekly", 58, 97), window("weekly Claude/GPT", 92, 97)])):
        result[name] = {"id": name, "name": "Google AI" if name == "google" else name.title(), "state": "ok", "plan": plan,
                        "remaining_percent": min(item["remaining_percent"] for item in windows),
                        "detail": " · ".join(format_codex_window(item) for item in windows), "windows": windows,
                        "renewal": {"at": now + 17 * 86400, "ends": False, "estimated": name == "claude"}}
    return result


if __name__ == "__main__":
    wanted = [name for name in sys.argv[1:] if name in NAMES] or list(NAMES)
    print(json.dumps(collect(wanted), indent=2))
