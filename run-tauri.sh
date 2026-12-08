#!/usr/bin/env bash
# run-tauri.sh — one-shot launcher for `tauri dev` INSIDE the devbox
# container, with the env wiring an agent (or a human) needs to see and drive
# the app:
#
#   - DISPLAY=:1               the Xvfb display backing the KasmVNC stream.
#   - DBUS_SESSION_BUS_ADDRESS the session bus that owns the Secret Service,
#                              picked dynamically: every `/tmp/dbus-*` socket
#                              is probed for `org.freedesktop.secrets`, so the
#                              `keyring` crate finds a libsecret backend.
#   - PATH                     nvm + cargo, so the package manager and cargo
#                              are visible to the inner `tauri dev`.
#
# Settings (environment): DEVBOX_REPO (required), DEVBOX_APP_DIR, DEVBOX_PM,
# DEVBOX_TAURI_CMD, DEVBOX_TAURI_ARGS. See README.md.
#
# Usage (normally via `devbox.sh tauri`; extra args go to `tauri dev`):
#   bash run-tauri.sh                  # tauri dev + DEVBOX_TAURI_ARGS
#   bash run-tauri.sh --release
set -euo pipefail

# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TAURI_APP_DIR="$(devbox_app_dir)"

log() { printf '\033[36m[run-tauri]\033[0m %s\n' "$*"; }

# ---------------------------------------------------------------------------
# 1. DISPLAY
# ---------------------------------------------------------------------------
export DISPLAY="${DISPLAY:-:1}"
if ! command -v xdpyinfo >/dev/null 2>&1 || ! xdpyinfo -display "$DISPLAY" >/dev/null 2>&1; then
  log "WARN: DISPLAY=$DISPLAY does not appear to be reachable. The Tauri"
  log "      window will fail to open. Inside the container we expect Xvfb"
  log "      to be backing :1 (the linuxserver/webtop default)."
fi

# ---------------------------------------------------------------------------
# 2. DBUS_SESSION_BUS_ADDRESS: find the bus that owns the Secret Service
# ---------------------------------------------------------------------------
# The webtop image spawns a per-XFCE-session dbus-daemon. After a few
# desktop relaunches there can be several `/tmp/dbus-*` sockets, only one of
# which has gnome-keyring (started on demand via its .service file) attached.
pick_dbus() {
  local sock addr
  for sock in /tmp/dbus-*; do
    [ -S "$sock" ] || continue
    addr="unix:path=$sock"
    if grep -q "boolean true" < <(DBUS_SESSION_BUS_ADDRESS="$addr" \
       timeout 2 dbus-send --session --print-reply --dest=org.freedesktop.DBus \
                 /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner \
                 string:org.freedesktop.secrets 2>/dev/null); then
      echo "$addr"
      return 0
    fi
  done
  return 1
}

# Autospawn gnome-keyring first (works once its .service file is in place).
# `timeout` keeps a stalled dbus daemon (a crash-looping xfce4-session) from
# blocking the launch.
for sock in /tmp/dbus-*; do
  [ -S "$sock" ] || continue
  DBUS_SESSION_BUS_ADDRESS="unix:path=$sock" \
    timeout 2 dbus-send --session --print-reply --dest=org.freedesktop.secrets \
              /org/freedesktop/secrets org.freedesktop.DBus.Peer.Ping \
              >/dev/null 2>&1 || true
done

if BUS_ADDR="$(pick_dbus)"; then
  export DBUS_SESSION_BUS_ADDRESS="$BUS_ADDR"
  log "DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS (Secret Service owner)"
else
  log "WARN: no dbus session bus owns org.freedesktop.secrets."
  log "      Keyring writes will hang unless your app has a file-based"
  log "      fallback for dev builds (see README, Troubleshooting)."
fi

# ---------------------------------------------------------------------------
# 3. Toolchain in PATH (nvm + cargo)
# ---------------------------------------------------------------------------
export NVM_DIR="$HOME/.nvm"
# shellcheck disable=SC1091
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh"
export PATH="$HOME/.cargo/bin:$PATH"

# Tracing defaults; a RUST_LOG from the calling environment still wins.
if [ -z "${RUST_LOG:-}" ] && [ -f "$HOME/.config/tauri-devbox-rust-log.env" ]; then
  set -a
  # shellcheck disable=SC1091
  . "$HOME/.config/tauri-devbox-rust-log.env"
  set +a
  log "RUST_LOG=$RUST_LOG (from ~/.config/tauri-devbox-rust-log.env)"
fi

# ---------------------------------------------------------------------------
# 4. Launch
# ---------------------------------------------------------------------------
cd "$TAURI_APP_DIR"
log "cwd=$(pwd)"
# Word splitting is intended: both are command lines the user wrote.
# shellcheck disable=SC2046,SC2086
set -- $(devbox_tauri_dev_cmd) ${DEVBOX_TAURI_ARGS:-} "$@"
log "launching: $*"
exec "$@"
