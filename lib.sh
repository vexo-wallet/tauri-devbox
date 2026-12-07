#!/usr/bin/env bash
# lib.sh — shared helpers, sourced by devbox.sh (host) and bootstrap.sh /
# run-tauri.sh (inside the container). Resolves the project settings from the
# DEVBOX_* environment variables (see README.md, "Configuration").

# Absolute path of the Tauri app directory (the one that has src-tauri/).
devbox_app_dir() {
  local repo="${DEVBOX_REPO:?DEVBOX_REPO must be set to the absolute path of your project}"
  local dir="${DEVBOX_APP_DIR:-.}"
  case "$dir" in
    /*) printf '%s\n' "$dir" ;;
    *)  printf '%s\n' "${repo%/}/${dir#./}" ;;
  esac
}

# Package manager: DEVBOX_PM, else guessed from the lockfile (app dir, then repo root).
devbox_pm() {
  if [ -n "${DEVBOX_PM:-}" ]; then printf '%s\n' "$DEVBOX_PM"; return 0; fi
  local d f
  for d in "$(devbox_app_dir)" "${DEVBOX_REPO:?}"; do
    for f in pnpm-lock.yaml:pnpm yarn.lock:yarn bun.lockb:bun bun.lock:bun package-lock.json:npm; do
      if [ -f "$d/${f%%:*}" ]; then printf '%s\n' "${f##*:}"; return 0; fi
    done
  done
  printf 'npm\n'
}

# `<pm> tauri dev` as a command line (DEVBOX_TAURI_CMD overrides it whole).
devbox_tauri_dev_cmd() {
  if [ -n "${DEVBOX_TAURI_CMD:-}" ]; then printf '%s\n' "$DEVBOX_TAURI_CMD"; return 0; fi
  case "$(devbox_pm)" in
    pnpm) printf 'pnpm tauri dev\n' ;;
    yarn) printf 'yarn tauri dev\n' ;;
    bun)  printf 'bun run tauri dev\n' ;;
    *)    printf 'npm run tauri -- dev\n' ;;
  esac
}

# Run a package binary (vite, …) through the project's package manager.
devbox_exec_cmd() {
  case "$(devbox_pm)" in
    pnpm) printf 'pnpm exec\n' ;;
    yarn) printf 'yarn\n' ;;
    bun)  printf 'bunx\n' ;;
    *)    printf 'npx\n' ;;
  esac
}
