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
echo ":: hermes + claude CLIs runnable and launcher wired up"
