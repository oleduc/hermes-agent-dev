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
#   CLAUDE_WORKDIR         working directory to serve (default: /workspace)
#   CLAUDE_RC_NAME         --name shown in the claude.ai session list
#   CLAUDE_PERMISSION_MODE --permission-mode value (e.g. bypassPermissions)
#   CLAUDE_CONFIG_DIR      folder holding the login AND .claude.json (default:
#                          ~/.claude plus ~/.claude.json). Point it at a mounted
#                          folder so everything survives container recreation.
set -euo pipefail

HERMES_ENTRYPOINT="/opt/hermes/docker/entrypoint-dispatch.sh"
AGENT="${AGENT:-hermes}"

login_help() {
  cat >&2 <<'EOF'

Remote Control needs a claude.ai subscription login (Pro, Max, Ultra, Team or
Enterprise). API keys, ANTHROPIC_AUTH_TOKEN, CLAUDE_CODE_OAUTH_TOKEN and
`claude setup-token` tokens are rejected by Remote Control.

Log in once, interactively, into a persistent config folder:

    docker run --rm -it \
      -v claude-config:/claude -e CLAUDE_CONFIG_DIR=/claude \
      --entrypoint bash <image>
    # then, inside the container:
    claude auth login        # press c to copy the URL, open it in any browser,
                             # paste the code back if asked
    claude remote-control    # answer "Enable Remote Control?" with y, then Ctrl+C

Afterwards start it with the same volume and AGENT=claude. See the README
section "Launch modes: Hermes or Claude Code (Remote Control)".
EOF
}

launch_claude() {
  # These take precedence over the subscription login in Claude Code's auth
  # order, and Remote Control refuses all of them, so a stray value would stop
  # it from starting even with a valid login mounted. Clear them.
  local var
  for var in ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN; do
    if [ -n "${!var:-}" ]; then
      echo ":: unsetting $var (Remote Control needs a claude.ai subscription login)" >&2
      unset "$var"
    fi
  done

  # Default to a dedicated folder: the image's working directory is the Hermes
  # install (/opt/hermes), which is not something to hand to a remote agent.
  local workdir="${CLAUDE_WORKDIR:-/workspace}"
  mkdir -p "$workdir"
  cd "$workdir"

  if [ -n "${CLAUDE_CONFIG_DIR:-}" ]; then
    mkdir -p "$CLAUDE_CONFIG_DIR"
  fi

  # Fail fast with guidance instead of letting Remote Control hang or exit
  # with a less helpful error. `claude auth status` prints JSON and exits
  # non-zero when nobody is logged in.
  local status
  if ! status="$(claude auth status 2>/dev/null)"; then
    echo "ERROR: Claude Code is not logged in, so Remote Control cannot start." >&2
    login_help
    exit 1
  fi
  # It also reports loggedIn=true for credentials Remote Control rejects
  # (values observed with Claude Code 2.1.352): authMethod "oauth_token"
  # (CLAUDE_CODE_OAUTH_TOKEN / ANTHROPIC_AUTH_TOKEN), "api_key"
  # (ANTHROPIC_API_KEY) and "api_key_helper" (apiKeyHelper setting). These can
  # still arrive through settings files after the unset above, so check what is
  # in use.
  local method
  method="$(jq -r '.authMethod // empty' 2>/dev/null <<<"$status" || true)"
  case "$method" in
    oauth_token|api_key|api_key_helper)
      echo "ERROR: Claude Code is authenticated with an API key or token (authMethod: $method), which Remote Control rejects." >&2
      login_help
      exit 1
      ;;
  esac

  # Pre-trust the working directory so the non-interactive "Trust <dir>?"
  # prompt cannot block startup. Documented key:
  #   projects["<path>"].hasTrustDialogAccepted = true   in .claude.json
  # which lives in CLAUDE_CONFIG_DIR when that is set (verified), else in $HOME.
  # Merge, don't clobber.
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
