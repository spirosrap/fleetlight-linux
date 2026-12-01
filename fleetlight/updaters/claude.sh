# Install or update the official Claude Code CLI to the checked release.
printf 'FLEETLIGHT_CLAUDE_UPDATE\nPHASE:Inspecting Claude CLI\n'
target_version=${FLEETLIGHT_EXPECTED_VERSION:-}
if ! printf '%s\n' "$target_version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
  printf 'UPDATE:target-invalid\nVERIFY:failed\n'; exit 2
fi
shell_bin=${SHELL:-/bin/sh}
# Omarchy 4.6 puts account dispatchers first on PATH: scripts named after the agents that run the real
# program found further along. The installation to update is that real program.
past_dispatchers='PATH=$(printf %s "$PATH" | sed -e "s|$HOME/.local/share/omarchy/agent-accounts/bin:||g" -e "s|:$HOME/.local/share/omarchy/agent-accounts/bin\$||"); '
# The `claude` a terminal runs, found the way the status check finds it: the login shell, then the
# interactive one, then this script's own PATH, and last the native installer's link. The shells get
# the PATH the job was started with, not the worker's, which puts ~/.local/bin first: with that, a
# forgotten native copy was updated in place of the mise one a terminal runs, and the same release
# was offered again at every check.
user_path=${FLEETLIGHT_USER_PATH:-$PATH}
find_claude() {
  for flag in -lc -ic; do
    found=$(PATH="$user_path" "$shell_bin" "$flag" "${past_dispatchers}command -v claude" 2>/dev/null | tail -n 1 | tr -d '\r')
    case "$found" in /*) if [ -f "$found" ] && [ -x "$found" ]; then printf '%s\n' "$found"; return; fi ;; esac
  done
  found=$(eval "${past_dispatchers}command -v claude" 2>/dev/null || true)
  case "$found" in /*) if [ -x "$found" ]; then printf '%s\n' "$found"; return; fi ;; esac
  for found in "$HOME/.local/bin/claude" "$HOME/.claude/local/claude"; do
    if [ -f "$found" ] && [ -x "$found" ]; then printf '%s\n' "$found"; return; fi
  done
}
active_path=$(find_claude)
version_of() {
  "$1" --version 2>/dev/null | awk 'NR == 1 { print $1 }' | tr -d '\r'
}
before_version=""
if [ -x "$active_path" ]; then
  before_version=$(version_of "$active_path")
fi
printf 'BEFORE_VERSION:%s\nTARGET_VERSION:%s\n' "$before_version" "$target_version"
if [ -n "$before_version" ] && python3 -c 'import re,sys; v=lambda x: tuple(map(int,x.split("."))); sys.exit(0 if all(re.fullmatch(r"\d+\.\d+\.\d+",x) for x in sys.argv[1:]) and v(sys.argv[1])>=v(sys.argv[2]) else 1)' "$before_version" "$target_version"; then
  printf 'ACTIVE_VERSION:%s\nUPDATE:current\nVERIFY:ok\n' "$before_version"; exit 0
fi
if [ ! -x "$active_path" ]; then
  mode=native
else
  real_path=$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$active_path")
  # Omarchy's ~/.local/bin/claude is a mise launcher script, not the native binary.
  # Only sniff text scripts: the native binary itself contains the string "mise ".
  launcher=""
  if [ "$(head -c 2 "$active_path" 2>/dev/null)" = '#!' ]; then
    launcher=$(head -c 500 "$active_path" 2>/dev/null)
  fi
  if printf '%s\n' "$active_path:$real_path" | grep -q '/mise/' || printf '%s\n' "$launcher" | grep -q 'mise '; then
    mode=mise
  else
    case "$active_path:$real_path" in
      *'node_modules/@anthropic-ai/claude-code/'*) mode=npm ;;
      *'/.local/share/claude/'*|*'/.local/bin/claude'*) mode=native ;;
      *) printf 'UPDATE:unsupported-installation\nVERIFY:failed\n'; exit 2 ;;
    esac
  fi
fi
printf 'UPDATE_MODE:%s\nPHASE:Installing Claude CLI using %s\n' "$mode" "$mode"
case "$mode" in
  mise)
    "$shell_bin" -ic "MISE_MINIMUM_RELEASE_AGE=0 mise use --global --yes claude@$target_version && mise reshim"
    status=$?
    if [ "$status" -ne 0 ]; then
      # mise's versions host can lag a new GitHub release by hours and answers 404 for it.
      printf 'PHASE:Installing Claude CLI using mise, directly from GitHub\n'
      "$shell_bin" -ic "MISE_USE_VERSIONS_HOST=false MISE_MINIMUM_RELEASE_AGE=0 mise use --global --yes claude@$target_version && mise reshim" \
        || { printf 'UPDATE:download-failed\nVERIFY:failed\n'; exit 1; } # Automatic updates retry this later.
      status=0
    fi
    ;;
  npm)
    "$shell_bin" -lc "npm install --global @anthropic-ai/claude-code@$target_version --registry=https://registry.npmjs.org"
    status=$?
    ;;
  native)
    curl -fsSL https://claude.ai/install.sh | bash -s "$target_version"
    status=$?
    ;;
esac
printf 'PHASE:Verifying the active Claude CLI version\n'
# Looked up again: mise keeps each release in its own folder, and a first install had no path before.
after=""
active_path=$(find_claude)
if [ -x "$active_path" ]; then after=$(version_of "$active_path"); fi
printf 'ACTIVE_VERSION:%s\n' "$after"
if [ "$status" -eq 0 ] && python3 -c 'import re,sys; v=lambda x: tuple(map(int,x.split("."))); sys.exit(0 if all(re.fullmatch(r"\d+\.\d+\.\d+",x) for x in sys.argv[1:]) and v(sys.argv[1])>=v(sys.argv[2]) else 1)' "$after" "$target_version"; then
  printf 'UPDATE:ok\nVERIFY:ok\n'; exit 0
fi
printf 'UPDATE:verification-failed\nVERIFY:failed\n'; exit 1
