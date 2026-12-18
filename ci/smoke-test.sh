#!/usr/bin/env bash
# Runtime smoke test for the built image.
#
# The PR/publish CI proves the image *builds*; this proves the two launchable
# CLIs actually *run* on top of our added layers, and that the dual-launch
# entrypoint is wired up. Invoked from the GitHub Actions workflow with a
# locally-loaded image ref, e.g.:
#
#   ci/smoke-test.sh hermes-agent-dev:ci
#
# We override the image entrypoint with `bash`: the default entrypoint launches
# the s6 supervision tree (a long-running server) and would both fail to exit
# and intercept leading-dash args like `--version`. Under `bash -c` the image's
# ENV PATH still applies, so `hermes` resolves to the /opt/hermes/bin shim
# (which re-execs as the hermes user) and `claude` resolves on PATH.
#
# Scope is deliberately a liveness check of the CLIs and launcher. We do NOT
# actually start `claude remote-control` (needs a claude.ai login + network)
# or the Hermes server; deeper runtime probes belong in local/manual testing.
# We do run Claude mode once with no login, through the real entrypoint, to
# check its login guard (that needs neither a login nor network).
set -euo pipefail

IMAGE="${1:?usage: smoke-test.sh <image-ref>}"

echo ":: smoke-testing ${IMAGE}"
docker run --rm --entrypoint bash "${IMAGE}" -c '
  set -euo pipefail
  # Base Hermes CLI still works on top of our layers. Accept --version,
  # falling back to --help for older/newer flag surfaces.
  hermes --version || hermes --help
  # Claude Code CLI is installed and runnable (the alternate launch mode).
  claude --version
  # Dual-launch entrypoint is present, executable and syntactically valid.
  test -x /usr/local/bin/container-entrypoint.sh
  bash -n /usr/local/bin/container-entrypoint.sh
  # The Hermes entrypoint the launcher hands off to in the default mode exists.
  test -x /opt/hermes/docker/entrypoint-dispatch.sh
'

# Claude mode with no login and stray token variables: the entrypoint must
# clear the variables (which would otherwise make `claude auth status` report
# a login that Remote Control rejects), then exit 1 with login guidance
# instead of starting or hanging.
echo ":: checking Claude mode login guard"
set +e
out="$(timeout 120 docker run --rm --network none \
  -e AGENT=claude -e CLAUDE_CODE_OAUTH_TOKEN=ci-bogus -e ANTHROPIC_API_KEY=ci-bogus \
  "${IMAGE}" 2>&1)"
rc=$?
set -e
printf '%s\n' "$out" | sed 's/^/   | /'
if [ "$rc" -ne 1 ] \
  || ! grep -q 'unsetting CLAUDE_CODE_OAUTH_TOKEN' <<<"$out" \
  || ! grep -q 'unsetting ANTHROPIC_API_KEY' <<<"$out" \
  || ! grep -q 'not logged in, so Remote Control cannot start' <<<"$out"; then
  echo "FAIL: expected exit 1 with token variables cleared and login guidance (got exit $rc)" >&2
  exit 1
fi
echo ":: hermes + claude CLIs runnable, launcher wired up, Claude login guard works"
