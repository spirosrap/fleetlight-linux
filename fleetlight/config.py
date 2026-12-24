"""Private, per-user configuration. Nothing is discovered or enrolled silently."""
import json
import os
from pathlib import Path
import re
import tempfile
from urllib.parse import urlparse

from .probe import valid_service


def config_path():
    return Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "fleetlight" / "fleet.json"


def state_path():
    return Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "fleetlight" / "history.json"


AGENTS = ("codex", "cursor", "claude", "google")
# Google AI quota is read through the Antigravity CLI, which most computers lack: shown once switched on.
AGENTS_OFF_BY_DEFAULT = ("google",)
# A systemd unit (system or user) or a launchd label, as the scheduled-jobs probe names them.
JOB_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9_.@:\\-]{0,199}")


def default_config():
    return {"version": 1, "refresh_seconds": 60, "auto_updates": False, "notifications": True,
            "agents": {"codex": True, "cursor": True, "claude": True, "google": False}, "hosts": [
        {"id": "local", "name": "This Computer", "local": True, "services": []}
    ]}


def enabled_agents(configuration):
    value = configuration.get("agents") if isinstance(configuration, dict) else {}
    if not isinstance(value, dict):
        value = {}
    return {name: bool(value.get(name, name not in AGENTS_OFF_BY_DEFAULT)) for name in AGENTS}


def google_billing_day(configuration):
    """Day of the month the Google AI plan renews (1-31), or None: nothing Fleetlight reads reports it."""
    value = configuration.get("google_billing_day") if isinstance(configuration, dict) else None
    return value if type(value) is int and 1 <= value <= 31 else None


def claude_billing_day(configuration):
    """Day of the month the Claude plan renews (1-31), or None to estimate it from the subscription start."""
    value = configuration.get("claude_billing_day") if isinstance(configuration, dict) else None
    return value if type(value) is int and 1 <= value <= 31 else None


def auto_updates_enabled(configuration):
    return isinstance(configuration, dict) and configuration.get("auto_updates") is True


APPEARANCES = ("auto", "dark", "light")


def appearance(configuration):
    """Colour scheme: dark unless the desktop asks for light ("auto"), or always dark or light."""
    value = configuration.get("appearance") if isinstance(configuration, dict) else None
    return value if value in APPEARANCES else "auto"


def notifications_enabled(configuration):
    """Desktop notifications for status changes are on unless explicitly disabled."""
    return isinstance(configuration, dict) and configuration.get("notifications", True) is True


# How long a problem must last before it alerts: blips that clear on their own stay quiet.
ALERT_AFTER_CHOICES = (0, 60, 180, 300, 600, 900)
ALERT_AFTER_DEFAULT = 300


def alert_after(configuration):
    """Seconds a new problem must last before it notifies or turns a computer amber; 0 alerts right away."""
    value = configuration.get("alert_after_seconds") if isinstance(configuration, dict) else None
    return value if type(value) is int and value in ALERT_AFTER_CHOICES else ALERT_AFTER_DEFAULT


def mobile_feed_enabled(configuration):
    """The feed for the Android companion is published only when asked for."""
    return isinstance(configuration, dict) and configuration.get("mobile_feed") is True


def validate(config):
    if not isinstance(config, dict) or config.get("version") != 1:
        raise ValueError("Expected configuration version 1")
    interval = config.get("refresh_seconds", 60)
    if type(interval) is not int or not 15 <= interval <= 3600:
        raise ValueError("Refresh interval must be between 15 and 3600 seconds")
    if "auto_updates" in config and type(config["auto_updates"]) is not bool:
        raise ValueError("auto_updates must be true or false")
    if "notifications" in config and type(config["notifications"]) is not bool:
        raise ValueError("notifications must be true or false")
    if "alert_after_seconds" in config and (type(config["alert_after_seconds"]) is not int
                                            or config["alert_after_seconds"] not in ALERT_AFTER_CHOICES):
        raise ValueError("alert_after_seconds must be one of " + ", ".join(map(str, ALERT_AFTER_CHOICES)))
    if "mobile_feed" in config and type(config["mobile_feed"]) is not bool:
        raise ValueError("mobile_feed must be true or false")
    if "appearance" in config and config["appearance"] not in APPEARANCES:
        raise ValueError("appearance must be auto, dark or light")
    if "claude_billing_day" in config and config["claude_billing_day"] is not None and (
            type(config["claude_billing_day"]) is not int or not 1 <= config["claude_billing_day"] <= 31):
        raise ValueError("claude_billing_day must be a day of the month between 1 and 31")
    if "google_billing_day" in config and config["google_billing_day"] is not None and (
            type(config["google_billing_day"]) is not int or not 1 <= config["google_billing_day"] <= 31):
        raise ValueError("google_billing_day must be a day of the month between 1 and 31")
    if "agents" in config:
        agents = config["agents"]
        if not isinstance(agents, dict) or any(name not in AGENTS or type(enabled) is not bool for name, enabled in agents.items()):
            raise ValueError("agents must enable or disable only Codex, Cursor, Claude and Google AI")
    hosts = config.get("hosts")
    if not isinstance(hosts, list) or not 1 <= len(hosts) <= 32:
        raise ValueError("Configure between 1 and 32 computers")
    ids = set()
    for host in hosts:
        if not isinstance(host, dict):
            raise ValueError("Each computer must be an object")
        ident = host.get("id", "")
        if not isinstance(ident, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", ident) or ident in ids:
            raise ValueError("Computer IDs must be unique and use letters, numbers, dots or dashes")
        ids.add(ident)
        if not isinstance(host.get("name"), str) or not 1 <= len(host["name"]) <= 80:
            raise ValueError("Computer names must contain 1–80 characters")
        if type(host.get("local", False)) is not bool:
            raise ValueError("local must be true or false")
        if "time_machine_share" in host:
            share = host["time_machine_share"]
            if not isinstance(share, str) or not re.fullmatch(r"[\w][\w .-]{0,79}", share):
                raise ValueError("time_machine_share must be the name of a dedicated Samba backup share")
        if "feed_id" in host and (not isinstance(host["feed_id"], str)
                                  or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", host["feed_id"])):
            raise ValueError("feed_id must use letters, numbers, dots or dashes")
        if not host.get("local"):
            alias = host.get("alias", "")
            if not isinstance(alias, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.@:-]{0,200}", alias):
                raise ValueError("Use an SSH alias or user@hostname without spaces or options")
        services = host.get("services", [])
        if not isinstance(services, list) or len(services) > 20:
            raise ValueError("At most 20 services are supported per computer")
        if not all(valid_service(s) for s in services):
            raise ValueError("Services must be unit names (launchd labels on a Mac), user:<unit>, port:<number> or http(s) URLs without commas")
        optional = host.get("optional_services", [])
        if not isinstance(optional, list) or any(not isinstance(s, str) or s not in services for s in optional):
            raise ValueError("optional_services must be a list of configured service names")
        quiet = host.get("quiet_jobs", [])
        if not isinstance(quiet, list) or len(quiet) > 80 or any(
                not isinstance(job, str) or not JOB_NAME.fullmatch(job) for job in quiet):
            raise ValueError("quiet_jobs must list scheduled job names (systemd units or launchd labels)")
    if "sites" in config:
        sites = config["sites"]
        if not isinstance(sites, list) or len(sites) > 16:
            raise ValueError("Configure at most 16 websites")
        for site in sites:
            if not isinstance(site, dict):
                raise ValueError("Each website must be an object")
            ident = site.get("id", "")
            if not isinstance(ident, str) or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", ident) or ident in ids:
                raise ValueError("Website IDs must be unique and use letters, numbers, dots or dashes")
            ids.add(ident)
            if not isinstance(site.get("name"), str) or not 1 <= len(site["name"]) <= 80:
                raise ValueError("Website names must contain 1–80 characters")
            urls = [site.get("url", "")]
            if "catalogue_metadata_url" in site:
                urls.append(site["catalogue_metadata_url"])
            for url in urls:
                if not isinstance(url, str) or len(url) > 300:
                    raise ValueError("Website URLs must be HTTPS addresses without credentials")
                parsed = urlparse(url)
                if (parsed.scheme != "https" or parsed.username or parsed.password or not parsed.hostname
                        or "." not in parsed.hostname or parsed.hostname.endswith(".")
                        or not re.fullmatch(r"[A-Za-z0-9.-]{1,253}", parsed.hostname)):
                    raise ValueError("Website URLs must be HTTPS addresses without credentials")
            age = site.get("max_age_hours", 4)
            if type(age) is not int or not 1 <= age <= 168:
                raise ValueError("Website max_age_hours must be between 1 and 168")
            key = site.get("timestamp_key")
            if key is not None and (not isinstance(key, str) or not re.fullmatch(
                    r"[A-Za-z][A-Za-z0-9_]{0,40}(?:\.[A-Za-z][A-Za-z0-9_]{0,40}){0,4}", key)):
                raise ValueError("timestamp_key must be a dotted JSON field name")
    return config


def atomic_json(path, value, indent=2):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, temporary = tempfile.mkstemp(prefix=".fleetlight-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            json.dump(value, stream, indent=indent, separators=None if indent else (",", ":"))
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def load(path=None):
    path = Path(path or config_path())
    if not path.exists():
        result = default_config()
        atomic_json(path, result)
        return result
    if path.stat().st_size > 128 * 1024:
        raise ValueError("Configuration is too large")
    return validate(json.loads(path.read_text()))
