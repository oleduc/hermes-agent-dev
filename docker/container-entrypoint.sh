#!/usr/bin/env bash
# Container entrypoint: launch EITHER the Hermes agent (default) or Claude Code
# in Remote Control server mode, chosen by the AGENT environment variable.
#
#   AGENT=hermes   (default)      -> hand off to the base image's Hermes entrypoint
#   AGENT=claude  / claude-code   -> run `claude remote-control` (server mode)
#
# Any arguments passed to the container are forwarded to the selected agent, so
# e.g. `docker run <image> chat -q hi` still works in the default Hermes mode.
#
# Tunables (claude mode):
#   CLAUDE_WORKDIR         working directory to serve (default: $PWD or /opt/data)
#   CLAUDE_RC_NAME         --name shown in the claude.ai session list
#   CLAUDE_PERMISSION_MODE --permission-mode value (e.g. bypassPermissions)
#   CLAUDE_CONFIG_DIR      where credentials/settings live (default: ~/.claude)
set -euo pipefail

HERMES_ENTRYPOINT="/opt/hermes/docker/entrypoint-dispatch.sh"
AGENT="${AGENT:-hermes}"

launch_claude() {
  local workdir="${CLAUDE_WORKDIR:-${PWD:-/opt/data}}"
  mkdir -p "$workdir"
  cd "$workdir"

  # Remote Control requires a claude.ai subscription login. API keys,
  # CLAUDE_CODE_OAUTH_TOKEN and setup-tokens do NOT work for it, so credentials
  # must be supplied at runtime via a mounted, already-logged-in config dir
  # (see the README). Fail fast with guidance instead of hanging on a prompt.
  if ! claude auth status >/dev/null 2>&1; then
    cat >&2 <<'EOF'
ERROR: Claude Code is not logged in, so Remote Control cannot start.

Remote Control needs a claude.ai subscription login; API keys and
setup-tokens are not supported. Mount a config directory that was logged in
(and that accepted Remote Control once) on another machine, e.g.:

    docker run -e AGENT=claude -v "$HOME/.claude:/root/.claude" <image>

or point CLAUDE_CONFIG_DIR at a mounted directory. See the README section
"Launch mode: Claude Code (Remote Control)".
EOF
    exit 1
  fi

  # Pre-trust the working directory so the non-interactive "Trust <dir>?"
  # prompt cannot block startup. Documented key:
  #   projects["<path>"].hasTrustDialogAccepted = true   in ~/.claude.json
  # (kept under CLAUDE_CONFIG_DIR when that is set). Merge, don't clobber.
  local cfg_home="${CLAUDE_CONFIG_DIR:-$HOME}"
  local trust_file="$cfg_home/.claude.json"
  local tmp
  mkdir -p "$cfg_home"
  tmp="$(mktemp)"
  if [ -s "$trust_file" ]; then
    jq --arg p "$workdir" '.projects[$p].hasTrustDialogAccepted = true' "$trust_file" > "$tmp" \
      && mv "$tmp" "$trust_file"
  else
    jq -n --arg p "$workdir" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$trust_file"
    rm -f "$tmp"
  fi

  local -a cmd=(claude remote-control)
  if [ -n "${CLAUDE_RC_NAME:-}" ]; then cmd+=(--name "$CLAUDE_RC_NAME"); fi
  if [ -n "${CLAUDE_PERMISSION_MODE:-}" ]; then cmd+=(--permission-mode "$CLAUDE_PERMISSION_MODE"); fi
  cmd+=("$@")
  echo ":: launching: ${cmd[*]}" >&2
  exec "${cmd[@]}"
}

case "$AGENT" in
  hermes|"")
    # Preserve the base image's behavior exactly: exec its entrypoint so the s6
    # supervision tree keeps PID 1 and all signals / CMD args pass through.
    exec "$HERMES_ENTRYPOINT" "$@"
    ;;
  claude|claude-code)
    launch_claude "$@"
    ;;
  *)
    echo "ERROR: unknown AGENT='$AGENT' (expected 'hermes' or 'claude')" >&2
    exit 1
    ;;
esac
