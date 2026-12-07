#!/usr/bin/env bash
# Bootstrap — runs INSIDE the devbox container the first time
# (`devbox.sh bootstrap` does it for you).
#
# Installs everything a Tauri 2 desktop app needs on Linux:
#   - Node (via nvm; DEVBOX_NODE_VERSION, default 22) + your package manager
#   - Rust stable + cargo + tauri-cli
#   - GTK 3 + WebKit2GTK 4.1 + libsoup-3 + ayatana-appindicator + librsvg
#   - gnome-keyring + libsecret-tools (so the Linux Secret Service exists for
#     any app that uses the `keyring` crate)
#   - imagemagick + xdotool + x11-apps (screenshots, key/click injection,
#     xwd/xdpyinfo): what the agent uses to drive the running app
#   - your project's JS dependencies (skip with DEVBOX_SKIP_INSTALL=1)
#
# Idempotent: safe to re-run.
set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

REPO="${DEVBOX_REPO:?DEVBOX_REPO must be set to the absolute path of your project}"
NODE_VERSION="${DEVBOX_NODE_VERSION:-22}"
PM="$(devbox_pm)"

log() { printf '\033[36m[bootstrap]\033[0m %s\n' "$*"; }

# ---------------------------------------------------------------------------
# 1. apt: native toolchain for Tauri WebKit + Secret Service + screenshots
# ---------------------------------------------------------------------------
log "disabling third-party repos shipped in the webtop base that have broken GPG"
# These repos (cloudflared, docker, nvidia, github-git-lfs) are not needed for
# Tauri builds and frequently fail GPG/key checks inside this container,
# causing `apt-get update` to abort under `set -e`. We move them aside so
# only the canonical Ubuntu repos are used.
for f in cloudflared docker nvidia git-lfs; do
  for path in /etc/apt/sources.list.d/*"${f}"*.list /etc/apt/sources.list.d/*"${f}"*.sources; do
    [ -f "$path" ] && sudo mv "$path" "${path}.disabled" || true
  done
done

log "apt update + install Tauri / WebKit / Secret Service / X tools"
sudo apt-get update -y || true
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  build-essential curl git pkg-config \
  libgtk-3-dev libwebkit2gtk-4.1-dev libsoup-3.0-dev \
  libayatana-appindicator3-dev librsvg2-dev \
  libssl-dev file wget xdg-utils \
  ca-certificates \
  gnome-keyring libsecret-tools \
  imagemagick xdotool x11-apps \
  at-spi2-core

# ---------------------------------------------------------------------------
# 2. Node via nvm + the project's package manager
# ---------------------------------------------------------------------------
export NVM_DIR="$HOME/.nvm"
if [ ! -s "$NVM_DIR/nvm.sh" ]; then
  log "installing nvm"
  curl -fsSL https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.1/install.sh | bash
fi
# shellcheck disable=SC1091
. "$NVM_DIR/nvm.sh"

log "installing node $NODE_VERSION via nvm"
nvm install "$NODE_VERSION"
nvm alias default "$NODE_VERSION"
nvm use "$NODE_VERSION"

if [ "$PM" != "npm" ] && ! command -v "$PM" >/dev/null 2>&1; then
  log "installing $PM"
  case "$PM" in
    pnpm) npm install -g "pnpm@${DEVBOX_PNPM_VERSION:-9}" ;;
    yarn|bun) npm install -g "$PM" ;;
    *) log "WARN: unknown package manager '$PM'; install it yourself" ;;
  esac
fi

# ---------------------------------------------------------------------------
# 3. Rust + tauri-cli
# ---------------------------------------------------------------------------
if ! command -v rustup >/dev/null 2>&1 && [ ! -x "$HOME/.cargo/bin/rustup" ]; then
  log "installing rustup"
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
fi
export PATH="$HOME/.cargo/bin:$PATH"

log "installing tauri-cli (cargo)"
cargo install tauri-cli --version '^2.0' --locked || true

# ---------------------------------------------------------------------------
# 4. Project dependencies + default RUST_LOG
# ---------------------------------------------------------------------------
if [ -z "${DEVBOX_SKIP_INSTALL:-}" ]; then
  log "installing project dependencies in $REPO ($PM install)"
  cd "$REPO"
  "$PM" install
fi

log "writing default RUST_LOG to ~/.config/tauri-devbox-rust-log.env"
mkdir -p "$HOME/.config"
cat > "$HOME/.config/tauri-devbox-rust-log.env" <<'EOF'
# Sourced by run-tauri.sh when RUST_LOG is not already set. Silences noise:
#   reqwest::retry   emits TRACE on every refused-as-non-retryable response.
#   reqwest::connect emits DEBUG on every new TCP connection.
# Override per run: RUST_LOG=... devbox.sh tauri
RUST_LOG="info,reqwest::retry=warn,reqwest::connect=info,h2=warn,hyper=warn"
EOF

log "DONE. From the host, launch the app with:  bash devbox.sh tauri"
