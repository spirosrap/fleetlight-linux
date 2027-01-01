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

    public static let install = #"""
    if command -v omarchy-update >/dev/null 2>&1; then
      # Unlike sudo -n true, validation can still require FIDO with mixed sudoers entries.
      # Fail before snapshots or package changes when native Omarchy cannot run unattended.
      if ! sudo -n -v >/dev/null 2>&1; then
        printf 'UPDATE:privilege-required\nERROR:Omarchy sudo validation requires local authentication\n'; exit 4
      fi
      export OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
      export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
      export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
      # Native -y preserves snapshots, keyrings, hooks, migrations, AUR and mise.
      # Omarchy's final reboot prompt must default to No in remote operation.
      omarchy_adapter=$(mktemp -d /tmp/fleetlight-omarchy-adapter.XXXXXX) || exit 5
      cat >"$omarchy_adapter/gum" <<'FLEETLIGHT_GUM'
    #!/bin/sh
    if [ "$1" = confirm ]; then
      # Background fleet jobs never authorize an implicit reboot or extra transaction.
      exit 1
    fi
    exec /usr/bin/gum "$@"
    FLEETLIGHT_GUM
      cat >"$omarchy_adapter/sudo" <<'FLEETLIGHT_SUDO'
    #!/bin/sh
    exec /usr/bin/sudo -n "$@"
    FLEETLIGHT_SUDO
      chmod 700 "$omarchy_adapter/gum" "$omarchy_adapter/sudo"
      export PATH="$omarchy_adapter:$PATH"
      omarchy-update -y </dev/null >"$update_log" 2>&1 || status=1
    else
      run_privileged pacman -Syu --noconfirm >"$update_log" 2>&1 || status=1
    fi
    """#
}
