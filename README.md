# hermes-agent-dev

A batteries-included, container development image built on top of
[`nousresearch/hermes-agent`](https://hub.docker.com/r/nousresearch/hermes-agent).
It layers a complete fullstack toolchain onto the Hermes agent so the agent
can build, test and ship software in **Python**, **Rust** and
**JavaScript/TypeScript** — covering both **web development** and **native
Linux (GUI) application development** — and can drive **Podman**, connect to
**SSH** hosts, and emit **Wake-on-LAN** packets.

- **Base image:** `docker.io/nousresearch/hermes-agent:stable` — tracks the latest **stable** Hermes release (Debian 13 "trixie"). Rebuild to pick up new Hermes versions; pin an exact tag/digest if you need reproducible builds.
- **Launchable as:** the **Hermes** agent (default) or **Claude Code in Remote Control mode** — see [Launch modes](#launch-modes-hermes-or-claude-code-remote-control).
- **Published to:** GitHub Container Registry — `ghcr.io/oleduc/hermes-agent-dev`
- **License:** MIT

---

## What's inside

### Languages & runtimes

| Language | Toolchain |
| --- | --- |
| **Python** | `python3`, `pip`, `venv`, `python3-dev`, [`uv`](https://github.com/astral-sh/uv), `pipx`, [`poetry`](https://python-poetry.org/) |
| **Rust** | `rustup` + stable toolchain (system-wide), `clippy`, `rustfmt`, `cargo-watch`, `cargo-edit` |
| **JS/TS** | Node.js 26 (matches the Hermes base requirement), `npm`, `pnpm` & `yarn` (via corepack), `typescript`, `ts-node` |

### Build & native toolchain

`build-essential` (gcc/g++/make), `clang`, `lld`, `cmake`, `ninja-build`,
`pkg-config`, `libssl-dev` — everything needed to compile native binaries and
link against system libraries.

### Native Linux GUI app development

- **GTK / Tauri:** `libgtk-3-dev`, `libglib2.0-dev`, `librsvg2-dev`,
  `libayatana-appindicator3-dev`, `libwebkit2gtk-4.1-dev`, `libsoup-3.0-dev`,
  plus the [`@tauri-apps/cli`](https://tauri.app/).
- **Electron / Qt / PySide runtime libraries:** the X11, GL/EGL, GBM/DRM,
  audio (ALSA) and accessibility libraries these frameworks need to launch a
  window (`libnss3`, `libgbm1`, `libgl1`, `libegl1`, `libasound2`,
  `libxkbcommon0`, `libxcomposite1`, `libxrandr2`, …).

> These give you a runnable native app toolchain. For an app to actually
> render a window at runtime you still need a display — an X/Wayland server on
> the host, an `Xvfb` virtual display in CI, or an `--device`/socket mount.

### Containers — Podman

`podman`, `buildah` and `skopeo`, configured for **rootless** operation
(`uidmap`, `slirp4netns`, `fuse-overlayfs`) plus `podman-compose`. The image
ships `/etc/containers/storage.conf` and `containers.conf` tuned to run inside
an unprivileged container/CI environment (fuse-overlayfs storage, cgroupfs
manager, file event logger).

### Networking

- **SSH:** `openssh-client`, `sshpass`, `rsync` for remote access and file sync.
- **Wake-on-LAN:** both `wakeonlan` (UDP magic packet) and `etherwake`
  (raw Ethernet frame) so you can wake hosts on the LAN.
- Diagnostics: `iproute2`, `iputils-ping`.

### Agent CLIs

- **Hermes** — the base image's `hermes` CLI and agent (the default launch mode).
- **Claude Code** — [`@anthropic-ai/claude-code`](https://www.npmjs.com/package/@anthropic-ai/claude-code)
  (`claude`), so the container can run as a Claude Code **Remote Control** server
  as an alternative to Hermes. See [Launch modes](#launch-modes-hermes-or-claude-code-remote-control).

### Misc CLI

`git`, `curl`, `wget`, `jq`, `ripgrep`, `unzip`, `xz-utils`, `gnupg`.

---

## Usage

### Pull the published image

```bash
podman pull ghcr.io/oleduc/hermes-agent-dev:latest
# or
docker pull ghcr.io/oleduc/hermes-agent-dev:latest
```

### Build locally

```bash
docker build -t hermes-agent-dev .
```

### Run an interactive shell

```bash
docker run --rm -it hermes-agent-dev bash
```

### Launch modes: Hermes or Claude Code (Remote Control)

The container's entrypoint selects which agent to run via the `AGENT`
environment variable:

| `AGENT` | What runs |
| --- | --- |
| _unset_ / `hermes` | **Default.** Hands off to the base image's Hermes entrypoint unchanged (full s6 supervision tree); arguments pass through, e.g. `docker run <image> chat -q "hi"`. |
| `claude` (or `claude-code`) | Runs `claude remote-control` — a Claude Code **Remote Control** server you drive from claude.ai / the Claude app. |

```bash
# Default — run Hermes exactly as the base image does
docker run --rm -it ghcr.io/oleduc/hermes-agent-dev:latest

# Claude Code in Remote Control mode
docker run --rm -it \
  -e AGENT=claude \
  -e CLAUDE_RC_NAME="hermes-dev container" \
  -v "$HOME/.claude:/root/.claude" \
  -v "$PWD:/workspace" -e CLAUDE_WORKDIR=/workspace \
  ghcr.io/oleduc/hermes-agent-dev:latest
```

**Remote Control prerequisites** (enforced/eased by the entrypoint):

- **Subscription login, supplied at runtime.** Remote Control needs a
  claude.ai subscription login — **API keys, `CLAUDE_CODE_OAUTH_TOKEN` and
  `setup-token` do _not_ work for it**. Mount a config directory that was
  already logged in with `claude auth login` on another machine (default
  `/root/.claude`, or set `CLAUDE_CONFIG_DIR`). The entrypoint runs
  `claude auth status` first and exits with a clear message if it isn't
  logged in, rather than hanging on a prompt.
- **One-time "Enable Remote Control" acceptance.** There is no documented
  headless way to accept this, so accept it once interactively on the machine
  whose config directory you mount (run `claude remote-control` there and
  answer the prompt); the acceptance then travels in that config.
- **Workspace trust** is handled for you: the entrypoint marks
  `CLAUDE_WORKDIR` trusted (`hasTrustDialogAccepted`) so the non-interactive
  trust prompt can't block startup.
- **Network:** outbound HTTPS to claude.ai must be reachable.

Tunables: `CLAUDE_WORKDIR` (dir to serve), `CLAUDE_RC_NAME` (`--name`),
`CLAUDE_PERMISSION_MODE` (`--permission-mode`, e.g. `bypassPermissions` for an
isolated container). Extra container arguments are appended to
`claude remote-control` verbatim.

### Verify the toolchains

```bash
docker run --rm hermes-agent-dev bash -lc '
  python3 --version && uv --version && poetry --version
  node --version && pnpm --version && tsc --version
  rustc --version && cargo --version && cargo clippy --version
  podman --version && buildah --version && skopeo --version
  ssh -V && wakeonlan --help | head -1
'
```

### Podman-in-container

Rootless Podman needs a user namespace. Run the container with the
appropriate namespace/keep-id options:

```bash
# Rootless podman inside the image
docker run --rm -it \
  --security-opt seccomp=unconfined \
  --security-opt label=disable \
  --device /dev/fuse \
  hermes-agent-dev bash -lc 'podman info && podman run --rm docker.io/library/alpine echo hello'
```

`--device /dev/fuse` enables the `fuse-overlayfs` storage driver; the
`--security-opt` flags relax the defaults enough for nested containers. On a
host with cgroups v2 you can drop `seccomp=unconfined`.

### Connect to an SSH host

```bash
docker run --rm -it \
  -v "$HOME/.ssh:/root/.ssh:ro" \
  hermes-agent-dev \
  ssh user@remote-host
```

### Emit a Wake-on-LAN packet

Wake-on-LAN broadcasts a "magic packet" on the local network, so the
container must share the host's network to reach the LAN broadcast domain:

```bash
# UDP magic packet (works across most setups)
docker run --rm --network host hermes-agent-dev \
  wakeonlan AA:BB:CC:DD:EE:FF

# Raw Ethernet frame on a specific interface (needs NET_RAW)
docker run --rm --network host --cap-add NET_RAW hermes-agent-dev \
  etherwake -i eth0 AA:BB:CC:DD:EE:FF
```

---

## Data persistence & upgrading

Hermes stores its persistent state (config, session database, etc.) under
**`/opt/data`** inside the container (the `hermes` user's home, declared as a
`VOLUME` by the base image). Mount a host directory or named volume there to
keep data across container recreations:

```bash
docker run -d --name hermes \
  -v "$HOME/.hermes:/opt/data" \
  -e HERMES_UID="$(id -u)" -e HERMES_GID="$(id -g)" \
  ghcr.io/oleduc/hermes-agent-dev:latest
```

`HERMES_UID`/`HERMES_GID` (default `10000`) set the UID/GID Hermes runs as, so
files created in the volume stay owned by your host user. Claude Code's
Remote Control credentials live separately in the config dir you mount for
that mode (default `/root/.claude`, or `CLAUDE_CONFIG_DIR`).

**Upgrading** (and existing volumes): this image tracks Hermes `:stable`, so
rebuilding/pulling a newer image is how you move to a newer Hermes. Per Nous's
guidance, the Docker upgrade path is simply *pull the newer image and recreate
the container* against the **same `/opt/data` volume** — Hermes migrates its
own on-disk data on startup; there is no separate migrate command for Docker
(`hermes update` is for non-container CLI installs). As with any stateful
upgrade, **back up the `/opt/data` volume before a major version jump** and
avoid downgrading onto data written by a newer version.

## Building & publishing (CI)

Images are built by
[`.github/workflows/publish.yml`](.github/workflows/publish.yml) via
`docker/build-push-action` with GitHub Actions layer caching:

- **On pull requests** (opened / updated / reopened) the `build` job builds
  the image, loads it, and runs a **runtime smoke test**
  ([`ci/smoke-test.sh`](ci/smoke-test.sh)) that runs the base `hermes` CLI and
  the `claude` CLI, and checks the dual-launch entrypoint is wired up — proving
  the image actually *runs* on top of our layers, not just that it builds.
  Nothing is pushed and no registry login happens.
- **On version tags** (`v*`) the `publish` job builds, runs the same smoke
  test, and only then publishes the semantic version tags below and updates
  `latest` to the same validated image. Merges to `main` do not publish an
  image.

Cut a release:

```bash
git tag v1.0.0
git push origin v1.0.0
```

This produces the following tags on `ghcr.io/oleduc/hermes-agent-dev`:

| Git tag | Image tags |
| --- | --- |
| `v1.2.3` | `1.2.3`, `1.2`, `1`, `latest` |

The workflow authenticates with the built-in `GITHUB_TOKEN` (needs
`packages: write`, already granted in the workflow), so no additional secrets
are required.

---

## Repository layout

```
.
├── Dockerfile                  # The image definition (see inline comments)
├── README.md                   # This file
├── LICENSE                     # MIT
├── docker/
│   └── container-entrypoint.sh # Dual-launch entrypoint (Hermes | Claude Code)
├── ci/
│   └── smoke-test.sh           # Runtime smoke test run by CI
└── .github/
    └── workflows/
        └── publish.yml         # PR build + smoke test; tag-triggered push to GHCR
```

## Extending the image

The `Dockerfile` groups packages by purpose with comments, so adding tooling
is straightforward — append to the relevant `apt-get`, `npm install -g`,
`cargo install` or `pipx install` step and rebuild. Keep related tools in the
same layer to avoid bloating the image with extra layers.
