"""Fail closed on private infrastructure, credentials and runtime files anywhere in the repository.

Each app folder has its own check too; this one also covers the top level and the workflows.
Set FLEETLIGHT_PRIVACY_DENYLIST (one term per line) to also refuse names that must never appear.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

PATTERNS = [
    r"-----BEGIN (?:OPENSSH |RSA |EC )?PRIVATE KEY-----", r"gh[pousr]_[A-Za-z0-9_]{20,}", r"AKIA[0-9A-Z]{16}",
    r"sk-[A-Za-z0-9_-]{20,}", r"\b100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d+\.\d+\b", r"\b192\.168\.\d+\.\d+\b",
    r"\b10\.\d+\.\d+\.\d+\b", r"\w+\.ts\.net", r"/(?:Users|home)/(?!user(?:/|\b)|example(?:/|\b))[A-Za-z0-9._-]+",
]
CHECKS = {"scripts/privacy_check.py", "linux/scripts/privacy_check.py", "android/scripts/privacy-check.sh",
          "ios/scripts/privacy-check.sh", "macos/Scripts/privacy_check.sh"}
RUNTIME = {"fleet.json", "history.json", "known_hosts", "id_ed25519", "keystore.properties", "Local.xcconfig"}
BINARY = {".png", ".jpg", ".jpeg", ".webp", ".icns", ".jar"}

root = Path(__file__).resolve().parent.parent
os.chdir(root)
deny = [t.strip().lower() for t in os.environ.get("FLEETLIGHT_PRIVACY_DENYLIST", "").splitlines() if t.strip()]
bad = set()
for raw in subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0"):
    path = Path(raw)
    if not raw or raw in CHECKS or not path.is_file():
        continue
    if path.name in RUNTIME or path.suffix in (".jks", ".keystore", ".apk", ".aab", ".mobileprovision", ".p12"):
        bad.add(raw)
        continue
    if path.suffix.lower() in BINARY:
        continue
    content = path.read_text(errors="replace")
    if any(re.search(pattern, content) for pattern in PATTERNS) or any(t in content.lower() for t in deny):
        bad.add(raw)
if bad:
    print("Privacy check failed: " + ", ".join(sorted(bad)), file=sys.stderr)
    sys.exit(1)
print("Privacy check passed for the whole repository")
