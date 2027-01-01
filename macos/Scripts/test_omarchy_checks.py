"""Exercise Fleetlight's generated commands on macOS without touching a real package manager."""
import json
from pathlib import Path
import socket
import subprocess
import sys
import tempfile


if sys.platform != "darwin":
    sys.exit("Run the macOS Fleetlight fixtures on a Mac.")
if len(sys.argv) == 1:
    commands = json.loads(subprocess.check_output(
        ["swift", "run", "FleetlightSelfTest", "--print-update-commands"],
        cwd=Path(__file__).resolve().parents[1],
    ))
else:
    # Also accept exported shell scripts for testing a specific build.
    commands = dict(zip(("check", "system", "desktop"), (Path(p).read_text() for p in sys.argv[1:])))

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    runtime = root / "run"
    runtime.mkdir()
    env = dict(PATH=f"{root}:/usr/bin:/bin", HOME=temp, TMPDIR=temp, XDG_RUNTIME_DIR=str(runtime),
               OMARCHY_PATH=str(root / "omarchy"), LC_ALL="C")
    calls = root / "calls"
    app = root / "app"
    (app / "resources").mkdir(parents=True)

    def tool(name, body):
        path = root / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o700)

    def execute(kind, **options):
        calls.write_text("")
        script = (commands[kind].replace("/usr/lib/chatgpt", str(app))
                  .replace("/usr/bin/chatgpt", str(root / "chatgpt"))
                  .replace("/usr/lib/modules", str(root / "modules"))
                  .replace("/var/run/reboot-required", str(root / "reboot-required"))
                  .replace("/run/reboot-required", str(root / "reboot-required"))
                  .replace("/proc/sys/kernel/random/boot_id", str(root / "boot-id"))
                  .replace("/usr/bin/sudo", str(root / "sudo")))
        result = subprocess.run(["/bin/sh", "-c", script], env={**env, **options},
                                text=True, capture_output=True, timeout=15)
        return result.returncode, result.stdout + result.stderr

    tool("uname", 'if [ "$1" = -r ]; then echo 7.3.10-1-omarchy; else echo Linux; fi')
    tool("id", "echo 1000")
    tool("sudo", 'exit 1')
    tool("pacman", '''case "$1" in
  -Qq) [ "$3" = linux-omarchy ] ;;
  -Qqo) [ "$3" = "$HOME/modules/7.3.10-1-omarchy/vmlinuz" ] && [ "$OWNED" = 1 ] ;;
  *) exit 0 ;;
esac''')
    if "restart" in commands:
        def verify_restart(expected, **options):
            code, out = execute("restart", **options)
            assert code == 0 and f"RESTART_REQUIREMENT:{expected}\n" in out, out

        modules = root / "modules" / "7.3.10-1-omarchy"
        modules.parent.mkdir()
        verify_restart("required")  # Running release removed.
        modules.mkdir()
        verify_restart("not-required")  # No package metadata for a custom kernel.
        (modules / "pkgbase").write_text("custom-build\n")
        verify_restart("not-required")
        (modules / "pkgbase").write_text("linux-omarchy\n")
        (modules / "vmlinuz").touch()
        verify_restart("required")  # Old modules kept by kernel-modules-hook.
        verify_restart("not-required", OWNED="1")
        marker = root / ".local/state/fleetlight/system-restart.json"
        marker.parent.mkdir(parents=True)
        marker.write_text(json.dumps({"boot_id": "boot-a"}))
        (root / "boot-id").write_text("boot-a\n")
        verify_restart("required", OWNED="1")
        (root / "boot-id").write_text("boot-b\n")
        verify_restart("not-required", OWNED="1")
        marker.unlink()
        (root / "reboot-required").touch()
        verify_restart("required", OWNED="1")
        (root / "reboot-required").unlink()
        tool("needs-restarting", 'exit "$RESTART_STATUS"')
        verify_restart("required", OWNED="1", RESTART_STATUS="1")
        verify_restart("unknown", OWNED="1", RESTART_STATUS="2")
        (root / "needs-restarting").unlink()
        print("Restart checks passed for replaced and retained kernels, current and custom kernels, and boot-specific requests.")
    tool("omarchy-update", 'echo unexpected >>"$HOME/calls"; exit 99')
    tool("checkupdates", 'echo "repo-tool 1 -> 2"')
    tool("yay", 'echo "aur-tool 1 -> 2"')
    tool("mise", "echo '" + json.dumps({"tool": {"current": "1.0.0", "latest": "2.0.0"}}) + "'")
    tool("omarchy-migrate", "echo migration-fixture.sh")
    code, out = execute("check")
    assert code == 0 and "PACKAGE_COUNT:4" in out, out
    if "restart" in commands:
        assert "REBOOT:required" in out, out
    for name in ["repo-tool", "aur:aur-tool", "mise:tool", "omarchy:migrations"]:
        assert "PACKAGE:" + name + "|" in out, out
    tool("checkupdates", "exit 1")
    code, out = execute("check")
    assert code != 0 and "STATUS:metadata-failed" in out and "STATUS:ok" not in out, out
    code, out = execute("system")
    assert code != 0 and "UPDATE:privilege-required" in out and not calls.read_text(), out

    # Mirror a typical Omarchy laptop: sudo permits unattended commands, but not separate validation.
    tool("sudo", '''[ "$1" = -n ] || exit 80
shift
case "$1" in
  true) exit 0 ;;
  pacman) exec "$@" ;;
  *) exit 81 ;;
esac''')
    tool("omarchy-update", '''set -e
echo native >>"$HOME/calls"
[ "$*" = -y ]
[ "$LC_ALL" = C.UTF-8 ] && [ "$OMARCHY_UPDATE_LOGGED" = 1 ] && [ "$OMARCHY_UPDATE_UNATTENDED" = 1 ] || exit 82
sudo true
if gum confirm reboot; then exit 83; fi
if [ -n "$EXPECT_DISPLAY" ]; then
  [ "$WAYLAND_DISPLAY" = "$EXPECT_DISPLAY" ]
else
  omarchy-restart-shell
fi
dirname "$(command -v gum)" >"$HOME/adapter"
if [ "$BUSY" = 1 ]; then echo "Update lock acquired by PID 789."; exit 1; fi
if [ "$FAIL" = 1 ]; then exit 1; fi
if [ "$STALE" != 1 ]; then set-version 2; fi''')
    tool("set-version", '''echo "$1" >"$HOME/version"
printf '{"version":"%s","codexAppBrand":"chatgpt","codexBuildFlavor":"prod"}\\n' "$1" >"$HOME/app/resources/linux-package-metadata.json"''')
    code, out = execute("system")
    assert code == 0 and "UPDATE:ok" in out and calls.read_text() == "native\n", out
    if "restart" in commands:
        assert "REBOOT:required" in out, out
    assert not Path((root / "adapter").read_text().strip()).exists()
    print("Omarchy system checks and noninteractive update passed.")
    if "desktop" not in commands:
        sys.exit(0)

    tool("checkupdates", "exit 0")
    tool("fakeroot", "exit 0")
    tool("pgrep", "exit 1")
    tool("chatgpt", "exit 1")
    tool("app/ChatGPT", "exit 1")
    tool("vercmp", 'if [ "$1" = "$2" ]; then echo 0; else echo -1; fi')
    tool("pacman", '''case "$1" in
  -Q) echo "openai-codex-desktop $(cat "$HOME/version")-1" ;;
  -Qoq) echo openai-codex-desktop ;;
  -Qkk) [ "$DAMAGED" != "$(cat "$HOME/version")" ] ;;
  -Si) echo "Version : 2-1" ;;
  -Syu) [ "$2" = --noconfirm ] || exit 84; echo pacman >>"$HOME/calls"; set-version 2 ;;
  *) exit 85 ;;
esac''')

    def desktop(marker, expected="", version="1", **options):
        subprocess.run([str(root / "set-version"), version], env=env, check=True)
        code, out = execute("desktop", **options)
        assert (code == 0) == (marker in ("VERIFY:current", "VERIFY:updated")), out
        assert marker in out and calls.read_text().strip() == expected, (out, calls.read_text())
        assert not list(root.glob("fleetlight-chatgpt-pacman-update.*"))
        return out

    desktop("VERIFY:current", version="2")
    desktop("UPDATE:installation-invalid", DAMAGED="1")
    desktop("UPDATE:install-failed", "native", FAIL="1")
    desktop("ERROR_KIND:package-manager-busy", "native", BUSY="1")
    desktop("UPDATE:post-install-invalid", "native", STALE="1")
    desktop("UPDATE:post-install-invalid", "native", DAMAGED="2")
    (runtime / "wayland-0.lock").touch()
    assert "SYSTEM_UPDATER:omarchy" in desktop("VERIFY:updated", "native")
    with socket.socket(socket.AF_UNIX) as display:
        display.bind(str(runtime / "wayland-1"))
        desktop("VERIFY:updated", "native", EXPECT_DISPLAY="wayland-1")
    (root / "omarchy").mkdir()
    (root / "omarchy-update").unlink()
    desktop("ERROR_KIND:omarchy-missing")
    (root / "omarchy").rmdir()
    assert "SYSTEM_UPDATER:omarchy" not in desktop("VERIFY:updated", "pacman")
    tool("sudo", "exit 1")
    desktop("UPDATE:permission-required")
    print("ChatGPT fixtures passed for Omarchy, plain Arch, Wayland, headless sessions, busy and failed upgrades, and package integrity.")
