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
| **JS/TS** | Node.js 26, `npm`, `pnpm` & `yarn`, `typescript`, `ts-node` (installed globally under `/usr/local`) |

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
- **Claude Code** — the `claude` CLI (self-contained native binary installed to
  `/usr/local/bin`), so the container can run as a Claude Code **Remote Control**
  server as an alternative to Hermes. See [Launch modes](#launch-modes-hermes-or-claude-code-remote-control).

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
```

#### Claude Code mode, step 1: log in once

Remote Control only accepts a **claude.ai subscription login** (Pro, Max,
Ultra, Team or Enterprise). It rejects API keys (`ANTHROPIC_API_KEY`,
`apiKeyHelper`), `ANTHROPIC_AUTH_TOKEN`, and `CLAUDE_CODE_OAUTH_TOKEN` /
`claude setup-token` tokens, so you can't pass a key in an environment
variable. Instead, log in once interactively into a persistent config folder:

```bash
docker run --rm -it \
  -v claude-config:/claude -e CLAUDE_CONFIG_DIR=/claude \
  --entrypoint bash ghcr.io/oleduc/hermes-agent-dev:latest

# inside the container:
claude auth login       # no browser here: press c to copy the login URL, open it
                        # in any browser, paste the code back if asked
claude remote-control   # answer "Enable Remote Control?" with y, then Ctrl+C
```

`CLAUDE_CONFIG_DIR` keeps the login (`.credentials.json`) **and** Claude
Code's settings file (`.claude.json`) in that one folder. With the default
(`~/.claude` mounted on its own), `.claude.json` sits outside the mount and is
lost whenever the container is recreated. The "Enable Remote Control?" prompt
has no non-interactive way to answer it, so a detached container that asked
again would never start.

#### Claude Code mode, step 2: run it

```bash
docker run -d --name claude-rc \
  -e AGENT=claude \
  -e CLAUDE_RC_NAME="hermes-dev container" \
  -v claude-config:/claude -e CLAUDE_CONFIG_DIR=/claude \
  -v "$PWD:/workspace" \
  ghcr.io/oleduc/hermes-agent-dev:latest
```

The session appears in your session list at claude.ai/code and in the Claude
app under `CLAUDE_RC_NAME`. On Team and Enterprise plans, an org admin must
first turn on Remote Control in the admin settings.

What the entrypoint does in this mode:

- **Clears `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` and
  `CLAUDE_CODE_OAUTH_TOKEN`.** They take precedence over the subscription
  login, so a stray value would block Remote Control even with a valid login
  mounted.
- **Checks the login** with `claude auth status`. It exits with login
  instructions if nobody is logged in, or if an API key or token is still in
  use (for example one set through a settings file), instead of hanging.
- **Trusts the working folder** (`hasTrustDialogAccepted` in `.claude.json`)
  so the trust prompt can't block startup.
- Runs `claude remote-control` in `CLAUDE_WORKDIR` (default `/workspace`;
  the image's own working directory is the Hermes install, `/opt/hermes`).

Tunables: `CLAUDE_WORKDIR` (folder to serve, default `/workspace`),
`CLAUDE_RC_NAME` (`--name`), `CLAUDE_PERMISSION_MODE` (`--permission-mode`),
`CLAUDE_CONFIG_DIR` (login + settings folder). Extra container arguments are
appended to `claude remote-control` verbatim. Outbound HTTPS to claude.ai must
be reachable.

#### Driving it from Claude Duet

[Claude Duet](https://claude.com/product/claude-duet) can start Claude Code
sessions and message running ones through Remote Control, so this container
needs no extra setup for it:

1. Log the container in (step 1) with **the same claude.ai account** Duet uses.
   Duet only sees Remote Control sessions on its own account.
2. Run it (step 2) with a recognizable `CLAUDE_RC_NAME`, so you can tell Duet
   which session to use.
3. Decide how much Duet may do unattended. With the default permission mode,
   actions that need approval wait for someone to approve them.
   `-e CLAUDE_PERMISSION_MODE=bypassPermissions` lets the session run tools
   without asking. Use it only in an isolated, throwaway container with no
   secrets or host mounts you aren't willing to expose.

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
login and settings live separately, in the folder `CLAUDE_CONFIG_DIR` points
at (the `claude-config` volume in the examples above).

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
  the `claude` CLI, checks the dual-launch entrypoint is wired up, and runs
  Claude mode once without a login to check its login guard — proving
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
