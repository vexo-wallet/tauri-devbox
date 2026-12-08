#!/usr/bin/env bash
# devbox.sh — the agent's remote-control surface for a Tauri 2 app running
# inside the devbox container (Xvfb + XFCE + WebKit2GTK, linuxserver/webtop).
#
# Run it from the HOST. Every subcommand is one round-trip and returns
# immediately, so an agent can chain operations without holding a shell.
#
# Usage:
#   bash devbox.sh <command> [args...]
#
# Commands:
#   up                          start the container, wait for the X display
#   down                        stop and remove the container (volumes kept)
#   reset                       restart the container (clears Xvfb zombies)
#   shell                       interactive shell as the container user `abc`
#   bootstrap                   run bootstrap.sh inside the container
#   tauri [args]                start `tauri dev` in the background; extra args
#                                go to tauri; returns at once, logs via tauri:logs
#   tauri:static [args]         build the frontend ONCE and run Tauri with no
#                                dev server and no cargo watch: immune to HMR
#                                storms when other tools edit linked packages
#   tauri:stop                  stop tauri dev / vite cleanly
#   tauri:logs [N]              last N lines (default 50) of the app's log
#   shot [path]                 screenshot of the whole display to a PNG on the
#                                host (default /tmp/devbox-screen.png)
#   click <x> <y>               left-click at display coordinates
#   key <keys>                  send an X keysym sequence ("Return", "ctrl+r")
#   type <text>                 type text into the focused window
#   focus [pattern]             raise + focus the window whose title matches the
#                                regex (default: $DEVBOX_WINDOW)
#   inspect                     window list, active window, screen resolution
#   state:wipe                  delete the paths in $DEVBOX_WIPE_PATHS (relative
#                                to the container HOME, /config) to reset app data
#   keyring:wipe                delete the container's gnome-keyring files
#   xfce:reset                  kill stray xfce4-session / panel / xfdesktop that
#                                pile up and exhaust Xvfb's max-clients limit
#
# Settings are environment variables (DEVBOX_REPO, DEVBOX_APP_DIR, DEVBOX_PM,
# DEVBOX_CONTAINER, ports, ...): see README.md, "Configuration".

# The single-quoted bodies of `docker exec ... bash -c` run inside the container
# on purpose: their variables must expand there, not on the host.
# shellcheck disable=SC2016
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

# The project root, mounted at the same absolute path inside the container.
DEVBOX_REPO="${DEVBOX_REPO:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
export DEVBOX_REPO
export DEVBOX_SCRIPTS_DIR="$SCRIPT_DIR"
CONTAINER_NAME="${DEVBOX_CONTAINER:-tauri-devbox}"
export DEVBOX_CONTAINER="$CONTAINER_NAME"
DEFAULT_DISPLAY="${DEVBOX_DISPLAY:-:1}"

# Where in the container the app's stdout/stderr lives between calls.
LOG_DIR_IN=/tmp/devbox-logs
LOG_FILE_IN="$LOG_DIR_IN/tauri-dev.log"
DIST_IN=/tmp/devbox-dist
OVERRIDE_IN=/tmp/devbox-tauri-override.json
SCRIPTS_IN=/opt/tauri-devbox

log()  { printf '\033[36m[devbox]\033[0m %s\n' "$*"; }
fail() { printf '\033[31m[devbox]\033[0m %s\n' "$*" >&2; exit 1; }

compose() {
  local files=(-f "$SCRIPT_DIR/docker-compose.yml")
  [ -n "${DEVBOX_NVIDIA:-}" ] && files+=(-f "$SCRIPT_DIR/docker-compose.nvidia.yml")
  docker compose -p "$CONTAINER_NAME" "${files[@]}" "$@"
}

# `-e NAME=value` for every project setting that is set on the host, plus the
# names listed in DEVBOX_PASSTHROUGH (e.g. "VITE_FOO NODE_ENV").
env_args() {
  local name
  for name in DEVBOX_REPO DEVBOX_APP_DIR DEVBOX_PM DEVBOX_TAURI_CMD DEVBOX_TAURI_ARGS \
              DEVBOX_NODE_VERSION DEVBOX_PNPM_VERSION DEVBOX_SKIP_INSTALL ${DEVBOX_PASSTHROUGH:-}; do
    if [ -n "${!name:-}" ]; then printf -- '-e\n%s=%s\n' "$name" "${!name}"; fi
  done
}

# Run a command in the container as `abc` with the project env.
cexec() {
  local args=() line
  while IFS= read -r line; do args+=("$line"); done < <(env_args)
  docker exec "${args[@]}" --user abc "$CONTAINER_NAME" "$@"
}

ensure_running() {
  if ! grep -qx "$CONTAINER_NAME" < <(docker ps --format '{{.Names}}'); then
    fail "container $CONTAINER_NAME is not running. Try: bash $0 up"
  fi
}

pick_dbus_inside() {
  # Same picker as run-tauri.sh, executed inside the container: the session
  # bus that owns the Secret Service.
  docker exec --user abc "$CONTAINER_NAME" bash -c '
    for sock in /tmp/dbus-*; do
      [ -S "$sock" ] || continue
      addr="unix:path=$sock"
      if DBUS_SESSION_BUS_ADDRESS="$addr" \
         dbus-send --session --print-reply --dest=org.freedesktop.DBus \
                   /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner \
                   string:org.freedesktop.secrets 2>/dev/null | grep -q "boolean true"; then
        echo "$addr"; exit 0
      fi
    done
  ' 2>/dev/null || true
}

# GUI commands need DISPLAY and the Secret-Service-bearing DBUS bus.
dx() {
  local dbus
  dbus="$(pick_dbus_inside)"
  docker exec \
    -e DISPLAY="$DEFAULT_DISPLAY" \
    ${dbus:+-e DBUS_SESSION_BUS_ADDRESS="$dbus"} \
    --user abc \
    "$CONTAINER_NAME" "$@"
}

dx_root() {
  docker exec --user root "$CONTAINER_NAME" "$@"
}

wait_for_display() {
  # Poll the X server rather than a log line: the browser-stream software in
  # the webtop image (KasmVNC, Selkies) changes between image versions.
  log "waiting for the X display $DEFAULT_DISPLAY..."
  local i
  for i in $(seq 1 90); do
    if docker exec -e DISPLAY="$DEFAULT_DISPLAY" --user abc "$CONTAINER_NAME" xdpyinfo >/dev/null 2>&1; then
      log "display up after ${i}s"
      return 0
    fi
    sleep 1
  done
  return 1
}

cmd_up() {
  log "docker compose up -d (repo: $DEVBOX_REPO)"
  compose up -d
  wait_for_display || fail "X display did not come up within 90s. docker logs $CONTAINER_NAME"
}

cmd_down() {
  log "docker compose down"
  compose down
}

cmd_reset() {
  log "restarting container (volumes preserved)"
  docker restart "$CONTAINER_NAME" >/dev/null
  wait_for_display || log "display not confirmed after 90s"
}

cmd_shell() {
  ensure_running
  exec docker exec -it --user abc "$CONTAINER_NAME" bash
}

cmd_bootstrap() {
  ensure_running
  log "running bootstrap.sh inside the container (first run takes several minutes)..."
  cexec bash "$SCRIPTS_IN/bootstrap.sh"
}

prepare_run() {
  # An earlier `docker exec --user root` may have left root-owned files in
  # /config; tauri-plugin-log and dconf then fail with EACCES.
  dx_root chown -R abc:abc /config/.local /config/.cache 2>/dev/null || true
  # Kill any prior dev server so we do not fight over the dev port / GTK init.
  cmd_tauri_stop --quiet || true
  dx_root mkdir -p "$LOG_DIR_IN"
  dx_root chown abc:abc "$LOG_DIR_IN"
}

# Start run-tauri.sh detached; its output goes to the log file.
launch() {
  local args=() line quoted
  while IFS= read -r line; do args+=("$line"); done < <(env_args)
  printf -v quoted '%q ' "$@"
  docker exec -d "${args[@]}" -e DISPLAY="$DEFAULT_DISPLAY" --user abc "$CONTAINER_NAME" \
    bash -lc "bash $SCRIPTS_IN/run-tauri.sh $quoted > $LOG_FILE_IN 2>&1"
}

cmd_tauri() {
  ensure_running
  prepare_run
  log "starting tauri dev (background); logs at container:${LOG_FILE_IN}"
  launch "$@"
  log "use: bash $0 tauri:logs   to tail"
}

cmd_tauri_static() {
  ensure_running
  prepare_run
  local app_dir build_cmd
  app_dir="$(devbox_app_dir)"
  build_cmd="${DEVBOX_STATIC_BUILD_CMD:-$(devbox_exec_cmd) vite build --mode development --outDir $DIST_IN --emptyOutDir}"
  log "building the frontend once into container:$DIST_IN (no dev server)"
  cexec bash -lc "
    export NVM_DIR=\$HOME/.nvm; . \$NVM_DIR/nvm.sh
    cd '$app_dir' && NODE_ENV=development $build_cmd
  " || { log "frontend build failed"; return 1; }
  cexec bash -c "printf '%s' '{\"build\":{\"devUrl\":null,\"frontendDist\":\"$DIST_IN\",\"beforeDevCommand\":null}}' > $OVERRIDE_IN"
  log "starting tauri (static frontend, --no-watch); logs at container:${LOG_FILE_IN}"
  launch --no-watch --config "$OVERRIDE_IN" "$@"
  log "rebuild + relaunch after a source change: bash $0 tauri:static"
}

cmd_tauri_stop() {
  local quiet=0
  [ "${1:-}" = "--quiet" ] && quiet=1
  ensure_running
  [ "$quiet" -eq 0 ] && log "stopping tauri dev / vite"
  # The [x] bracket trick keeps pkill from matching its own command line.
  local pattern='[t]auri dev|[v]ite' proc="${DEVBOX_PROC:-}"
  [ -n "$proc" ] && pattern="$pattern|[${proc:0:1}]${proc:1}"
  docker exec --user abc "$CONTAINER_NAME" bash -c 'pkill -f "$1" 2>/dev/null || true; sleep 1' _ "$pattern" || true
}

cmd_tauri_logs() {
  ensure_running
  local n="${1:-50}"
  docker exec --user abc "$CONTAINER_NAME" tail -n "$n" "$LOG_FILE_IN" 2>/dev/null \
    || fail "no tauri log file at $LOG_FILE_IN"
}

cmd_shot() {
  ensure_running
  local out="${1:-/tmp/devbox-screen.png}"
  # Capture and convert inside the container (imagemagick is installed by
  # bootstrap.sh), so the host needs nothing but docker.
  dx bash -c '
    xwd -display "$DISPLAY" -root -silent -out /tmp/devbox-screen.xwd
    if command -v magick >/dev/null 2>&1; then magick xwd:/tmp/devbox-screen.xwd png:/tmp/devbox-screen.png
    elif command -v convert >/dev/null 2>&1; then convert xwd:/tmp/devbox-screen.xwd png:/tmp/devbox-screen.png
    else echo "imagemagick is missing in the container: run devbox.sh bootstrap" >&2; exit 1; fi
  '
  docker cp "$CONTAINER_NAME":/tmp/devbox-screen.png "$out" >/dev/null
  log "screenshot -> $out ($(stat -c%s "$out") bytes)"
}

cmd_click() {
  ensure_running
  [ $# -eq 2 ] || fail "usage: click <x> <y>"
  dx xdotool mousemove "$1" "$2" click 1
  log "clicked at ($1,$2)"
}

cmd_key() {
  ensure_running
  [ $# -eq 1 ] || fail "usage: key <keysym>"
  dx xdotool key "$1"
  log "sent key: $1"
}

cmd_type() {
  ensure_running
  [ $# -eq 1 ] || fail "usage: type <text>"
  # `--clearmodifiers --delay 8` keeps fast typing reliable on Xvfb.
  dx xdotool type --clearmodifiers --delay 8 "$1"
  log "typed: ${1:0:60}$([ ${#1} -gt 60 ] && echo "...")"
}

cmd_focus() {
  ensure_running
  local pat="${1:-${DEVBOX_WINDOW:-}}"
  [ -n "$pat" ] || fail "usage: focus <title-regex> (or set DEVBOX_WINDOW)"
  dx bash -c '
    wid=$(xdotool search --onlyvisible --name "$1" | head -1)
    [ -n "$wid" ] || { echo "window not found"; exit 1; }
    xdotool windowactivate --sync "$wid"
  ' _ "$pat"
  log "focused window matching: $pat"
}

cmd_inspect() {
  ensure_running
  log "screen resolution"
  dx xdpyinfo | awk '/dimensions:/ {print "  "$0}'
  log "windows on display $DEFAULT_DISPLAY"
  dx bash -c '
    for wid in $(xdotool search --onlyvisible "" 2>/dev/null); do
      name=$(xdotool getwindowname "$wid" 2>/dev/null)
      [ -n "$name" ] && printf "  %s  %s\n" "$wid" "$name"
    done
  '
  log "active focus"
  dx bash -c '
    wid=$(xdotool getactivewindow 2>/dev/null)
    [ -n "$wid" ] && xdotool getwindowname "$wid"
  '
}

cmd_state_wipe() {
  ensure_running
  [ -n "${DEVBOX_WIPE_PATHS:-}" ] || fail "set DEVBOX_WIPE_PATHS (space-separated paths/globs under /config, e.g. '.local/share/com.example.app*')"
  local p full
  for p in $DEVBOX_WIPE_PATHS; do
    case "$p" in
      *..*) fail "refusing path with '..': $p" ;;
      /config/*) full="$p" ;;
      /*) fail "absolute paths must be under /config: $p" ;;
      *) full="/config/$p" ;;
    esac
    log "removing $full"
    # The glob is expanded by the container's shell, as root.
    dx_root sh -c 'rm -rf -- $1' _ "$full"
  done
  dx_root chown -R abc:abc /config/.local /config/.cache 2>/dev/null || true
}

cmd_keyring_wipe() {
  ensure_running
  log "removing the container's gnome-keyring files (/config/.local/share/keyrings)"
  dx rm -rf /config/.local/share/keyrings
}

cmd_xfce_reset() {
  ensure_running
  log "killing duplicate xfce4-session / panel / desktop processes"
  dx bash -c '
    pkill -f "xfce4-session" 2>/dev/null || true
    pkill -f "xfce4-panel"   2>/dev/null || true
    pkill -f "xfdesktop"     2>/dev/null || true
    pkill -f "Thunar"        2>/dev/null || true
    sleep 1
    nohup xfwm4       >/dev/null 2>&1 &
    sleep 1
    nohup xfce4-panel >/dev/null 2>&1 &
    nohup xfdesktop   >/dev/null 2>&1 &
  '
}

case "${1:-}" in
  up)             shift; cmd_up "$@" ;;
  down)           shift; cmd_down "$@" ;;
  reset)          shift; cmd_reset "$@" ;;
  shell)          shift; cmd_shell "$@" ;;
  bootstrap)      shift; cmd_bootstrap "$@" ;;
  tauri)          shift; cmd_tauri "$@" ;;
  tauri:static)   shift; cmd_tauri_static "$@" ;;
  tauri:stop)     shift; cmd_tauri_stop "$@" ;;
  tauri:logs)     shift; cmd_tauri_logs "$@" ;;
  shot)           shift; cmd_shot "$@" ;;
  click)          shift; cmd_click "$@" ;;
  key)            shift; cmd_key "$@" ;;
  type)           shift; cmd_type "$@" ;;
  focus)          shift; cmd_focus "$@" ;;
  inspect)        shift; cmd_inspect "$@" ;;
  state:wipe)     shift; cmd_state_wipe "$@" ;;
  keyring:wipe)   shift; cmd_keyring_wipe "$@" ;;
  xfce:reset)     shift; cmd_xfce_reset "$@" ;;
  *)
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
