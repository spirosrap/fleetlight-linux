import Foundation

/// Omarchy manages repository packages, AUR tools, mise and user migrations together.
public enum OmarchyCommands {
    public static let availability = #"""
    if command -v omarchy-update >/dev/null 2>&1; then
      export OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
      if command -v yay >/dev/null 2>&1; then
        yay -Qua --color never >"$package_file.aur" 2>"$metadata_log"
        aur_status=$?
        if [ "$aur_status" -gt 1 ] || { [ "$aur_status" -ne 0 ] && [ -s "$metadata_log" ]; }; then
          printf 'PKG_MGR:pacman\nSTATUS:package-check-failed\nERROR:AUR availability check failed\n'; exit 5
        fi
        awk 'NF >= 4 && $3 == "->" {print "aur:" $1, $2, $3, $4}' "$package_file.aur" >>"$package_file"
      fi
      if command -v mise >/dev/null 2>&1; then
        MISE_MINIMUM_RELEASE_AGE=0 mise outdated --json >"$package_file.mise" 2>"$metadata_log"
        mise_status=$?
        if [ "$mise_status" -gt 1 ] || ! jq -e 'type == "object" and all(.[]; type == "object" and (.current | type == "string") and (.latest | type == "string"))' "$package_file.mise" >/dev/null 2>&1; then
          printf 'PKG_MGR:pacman\nSTATUS:package-check-failed\nERROR:mise availability check failed\n'; exit 5
        fi
        jq -r 'to_entries[] | select(.value.current != .value.latest) | "mise:\(.key) \(.value.current) -> \(.value.latest)"' "$package_file.mise" >>"$package_file"
      fi
      if command -v omarchy-migrate >/dev/null 2>&1; then
        omarchy-migrate --pending >"$package_file.migrations" 2>"$metadata_log"
        migration_status=$?
        if [ "$migration_status" -gt 1 ]; then
          printf 'PKG_MGR:pacman\nSTATUS:package-check-failed\nERROR:Omarchy migration check failed\n'; exit 5
        fi
        if [ -s "$package_file.migrations" ]; then
          printf 'omarchy:migrations pending -> required\n' >>"$package_file"
        fi
      fi
    fi
    """#

    /// Shared by full Linux upgrades and ChatGPT upgrades. Each caller checks sudo -n true
    /// before reaching this point and provides run_privileged, update_log and status.
    public static let install = #"""
    if command -v omarchy-update >/dev/null 2>&1 || [ -x "${OMARCHY_PATH:-/usr/share/omarchy}/bin/omarchy-update" ]; then
      printf 'SYSTEM_UPDATER:omarchy\n'
      (
        # Keep the adapters and desktop environment local to the native updater.
        export OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
        export OMARCHY_UPDATE_LOGGED=1 OMARCHY_UPDATE_UNATTENDED=1
        # Under LC_ALL=C, Qt can add a warning to the lock status JSON.
        export LC_ALL=C.UTF-8
        export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
        export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
        omarchy_adapter=$(mktemp -d /tmp/fleetlight-omarchy-adapter.XXXXXX) || exit 1
        trap 'rm -rf "$omarchy_adapter"' EXIT
        # SSH usually lacks WAYLAND_DISPLAY. Only use a live session socket.
        if [ -z "${WAYLAND_DISPLAY:-}" ]; then
          for display in "$XDG_RUNTIME_DIR"/wayland-[0-9]*; do
            [ -S "$display" ] || continue
            export WAYLAND_DISPLAY="${display##*/}"
            break
          done
        fi
        if [ -z "${WAYLAND_DISPLAY:-}" ]; then
          printf '#!/bin/sh\nexit 0\n' >"$omarchy_adapter/omarchy-restart-shell" || exit 1
          chmod 700 "$omarchy_adapter/omarchy-restart-shell" || exit 1
        fi
        # Older releases ask gum for a reboot. Keep all sudo calls noninteractive,
        # including the native updater's own authorization and keepalive checks.
        cat >"$omarchy_adapter/gum" <<'FLEETLIGHT_GUM' || exit 1
    #!/bin/sh
    if [ "$1" = confirm ]; then
      exit 1
    fi
    exec /usr/bin/gum "$@"
    FLEETLIGHT_GUM
        cat >"$omarchy_adapter/sudo" <<'FLEETLIGHT_SUDO' || exit 1
    #!/bin/sh
    exec /usr/bin/sudo -n "$@"
    FLEETLIGHT_SUDO
        chmod 700 "$omarchy_adapter/gum" "$omarchy_adapter/sudo" || exit 1
        export PATH="$omarchy_adapter:$OMARCHY_PATH/bin:$PATH"
        omarchy-update -y
      ) </dev/null >"$update_log" 2>&1 || {
        status=1
        if grep -q 'Update lock acquired by PID' "$update_log"; then
          printf 'ERROR_KIND:package-manager-busy\n'
        fi
      }
    elif [ -d "${OMARCHY_PATH:-/usr/share/omarchy}" ] ||
         [ -f /usr/share/libalpm/hooks/00-omarchy-update-guard.hook ] ||
         grep -Eq '^ID="?omarchy"?$' /etc/os-release 2>/dev/null; then
      printf 'ERROR_KIND:omarchy-missing\n'
      status=1
    else
      run_privileged pacman -Syu --noconfirm >"$update_log" 2>&1 || status=1
    fi
    """#
}
