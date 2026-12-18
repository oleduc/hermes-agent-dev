# syntax=docker/dockerfile:1

# Hermes Agent Dev — a batteries-included development image built on top of
# the Nous Research Hermes agent image. It provides complete toolchains for
# fullstack development in Python, Rust and JavaScript/TypeScript, covering
# both web development and native Linux (GUI) application development, plus
# tooling to drive Podman, connect to SSH hosts and emit Wake-on-LAN packets.
#
# Base image: track the Hermes "stable" channel so rebuilds pick up the latest
# stable release (Nous's recommended Docker tag). Hermes upgrades in place
# against the existing /opt/data volume — see the README "Upgrading" section.
# For fully reproducible builds, pin an exact version (e.g. :v1.0.7) or a
# digest instead.
FROM docker.io/nousresearch/hermes-agent:stable

# Non-interactive apt for reproducible, unattended builds.
ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# ---------------------------------------------------------------------------
# System packages
# ---------------------------------------------------------------------------
# Grouped by purpose so the layer is easy to audit and extend:
#   * Core CLI / VCS / build essentials for native compilation
#   * Networking: SSH client (+ sshpass) and Wake-on-LAN emitters
#   * Podman ecosystem (rootless-capable): podman, buildah, skopeo
#   * Native Linux app dev: GTK/WebKitGTK (Tauri/GTK), plus the X/GL/audio
#     runtime libraries that Electron and Qt apps need to launch
RUN apt-get update && apt-get install -y --no-install-recommends \
        # --- core / build ---
        git \
        curl \
        wget \
        ca-certificates \
        gnupg \
        lsb-release \
        unzip \
        xz-utils \
        jq \
        ripgrep \
        build-essential \
        pkg-config \
        cmake \
        ninja-build \
        clang \
        lld \
        libssl-dev \
        # --- python ---
        python3 \
        python3-pip \
        python3-venv \
        python3-dev \
        pipx \
        # --- networking: ssh + wake-on-lan ---
        openssh-client \
        sshpass \
        rsync \
        iproute2 \
        iputils-ping \
        wakeonlan \
        etherwake \
        # --- podman ecosystem (rootless deps included) ---
        podman \
        buildah \
        skopeo \
        uidmap \
        slirp4netns \
        fuse-overlayfs \
        # --- native Linux GUI dev toolkits ---
        libgtk-3-dev \
        libglib2.0-dev \
        librsvg2-dev \
        libayatana-appindicator3-dev \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# GUI runtime libraries that Electron / Qt / PySide need to launch. Several of
# these were renamed with a `t64` suffix in the 64-bit time_t transition
# (e.g. libasound2 -> libasound2t64), and names vary by base release, so
# install them best-effort per-package rather than failing the whole build.
RUN apt-get update \
    && for pkg in \
        libnss3 \
        libcups2 libcups2t64 \
        libatk1.0-0 libatk1.0-0t64 \
        libatk-bridge2.0-0 libatk-bridge2.0-0t64 \
        libasound2 libasound2t64 \
        libdrm2 libgbm1 libgl1 libegl1 \
        libxkbcommon0 libxcomposite1 libxdamage1 \
        libxrandr2 libxfixes3 libxext6 libxi6 ; do \
        apt-get install -y --no-install-recommends "$pkg" \
            || echo "hermes-agent-dev: optional GUI runtime lib '$pkg' unavailable, skipping" ; \
    done \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# WebKitGTK + libsoup for Tauri. The package names differ across Debian/Ubuntu
# releases (4.1/soup-3.0 on newer, 4.0/soup2.4 on older), so try the modern
# names first and transparently fall back to the legacy ones.
RUN apt-get update \
    && ( apt-get install -y --no-install-recommends \
            libwebkit2gtk-4.1-dev libsoup-3.0-dev \
      || apt-get install -y --no-install-recommends \
            libwebkit2gtk-4.0-dev libsoup2.4-dev ) \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Node.js 26 + JS/TS tooling
# ---------------------------------------------------------------------------
# Node 26 toolchain for JS/TS development, installed explicitly so the system
# `node` on PATH is a known-good modern version for our tooling (and no older
# than the base image's managed runtime).
RUN curl -fsSL https://deb.nodesource.com/setup_26.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* \
    # Install the package managers (pnpm, yarn) and the TypeScript toolchain
    # directly with npm, forced to the /usr/local prefix so the binaries land
    # on PATH regardless of where the base image's managed Node points npm's
    # global prefix. (We deliberately avoid corepack: on this base its shim
    # isn't placed on PATH.)
    && npm install -g --prefix /usr/local \
         pnpm yarn typescript ts-node @tauri-apps/cli

# ---------------------------------------------------------------------------
# Claude Code CLI (alternate launch mode — see docker/container-entrypoint.sh)
# ---------------------------------------------------------------------------
# Install the self-contained native `claude` binary to a SYSTEM path. Both the
# npm package and install.sh place the binary under $HOME, which on this base
# is /opt/data — a declared VOLUME whose build-time contents are discarded at
# runtime. Fetching the (glibc, amd64) binary straight to /usr/local/bin makes
# `claude` available to any runtime user, independent of $HOME and the volume.
# Checksum-verified against the release manifest; `--version` sanity-checks it.
RUN set -eux; \
    base="https://downloads.claude.ai/claude-code-releases"; \
    ver="$(curl -fsSL "$base/latest")"; \
    sum="$(curl -fsSL "$base/$ver/manifest.json" | jq -r '.platforms["linux-x64"].checksum')"; \
    curl -fsSL -o /usr/local/bin/claude "$base/$ver/linux-x64/claude"; \
    echo "${sum}  /usr/local/bin/claude" | sha256sum -c -; \
    chmod 0755 /usr/local/bin/claude; \
    claude --version

# ---------------------------------------------------------------------------
# Rust (system-wide via rustup) + native-dev components and tooling
# ---------------------------------------------------------------------------
ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --no-modify-path --profile minimal \
    # clippy + rustfmt for linting/formatting (added separately; rustup-init
    # only accepts one value per --component flag).
    && rustup component add clippy rustfmt \
    # A couple of ubiquitous cargo helpers.
    && cargo install --locked cargo-watch cargo-edit \
    && chmod -R a+w /usr/local/rustup /usr/local/cargo

# ---------------------------------------------------------------------------
# Python tooling: uv (fast resolver/installer) + pipx-managed apps
# ---------------------------------------------------------------------------
ENV PATH=/root/.local/bin:$PATH \
    PIPX_HOME=/usr/local/pipx \
    PIPX_BIN_DIR=/usr/local/bin
RUN curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh \
    && pipx install poetry \
    && pipx install podman-compose

# ---------------------------------------------------------------------------
# Rootless Podman configuration
# ---------------------------------------------------------------------------
# Use fuse-overlayfs and disable cgroups so Podman works inside unprivileged
# containers/CI without a systemd session.
RUN mkdir -p /etc/containers \
    && printf '[storage]\ndriver = "overlay"\n\n[storage.options.overlay]\nmount_program = "/usr/bin/fuse-overlayfs"\n' \
        > /etc/containers/storage.conf \
    && printf '[engine]\ncgroup_manager = "cgroupfs"\nevents_logger = "file"\n' \
        > /etc/containers/containers.conf

# ---------------------------------------------------------------------------
# Dual-launch entrypoint: Hermes (default) or Claude Code Remote Control
# ---------------------------------------------------------------------------
# Fail the build loudly if the base image ever moves its entrypoint, so the
# default (Hermes) launch can't silently break — the launcher execs this path.
RUN test -x /opt/hermes/docker/entrypoint-dispatch.sh \
    || { echo "ERROR: base Hermes entrypoint moved; update docker/container-entrypoint.sh" >&2; exit 1; }

COPY docker/container-entrypoint.sh /usr/local/bin/container-entrypoint.sh
RUN chmod +x /usr/local/bin/container-entrypoint.sh
# AGENT=hermes (default) preserves the base behavior exactly; AGENT=claude runs
# `claude remote-control`. The base CMD is empty and stays empty.
ENTRYPOINT ["/usr/local/bin/container-entrypoint.sh"]

LABEL org.opencontainers.image.title="hermes-agent-dev" \
      org.opencontainers.image.description="Fullstack (Python/Rust/JS-TS) + native Linux app dev image with Podman, SSH and Wake-on-LAN tooling, launchable as Hermes or Claude Code (Remote Control), built on nousresearch/hermes-agent." \
      org.opencontainers.image.source="https://github.com/oleduc/hermes-agent-dev" \
      org.opencontainers.image.licenses="MIT"
