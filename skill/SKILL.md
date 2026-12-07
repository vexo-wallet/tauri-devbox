---
name: tauri-devbox
description: >
  End-to-end debugging, navigation, and visual testing of Tauri 2 desktop apps
  via a Linux devbox container (Xvfb + XFCE + WebKit2GTK). Use when the user
  asks to launch / debug / e2e-test the desktop app, when you need to take
  screenshots of the running Tauri window, when you need to read its dev
  server / console / Rust logs, or when reproducing a desktop-only bug. Also
  use when scaffolding a new Tauri 2 app: this skill encodes every Linux
  papercut (gnome-keyring + Secret Service, Xvfb max-clients, dbus session
  selection, WebKit DRI3, GTK dialog aborts) you need to solve once.
version: 1.0.0
---

# Tauri Devbox: End-to-End Desktop Debugging

This skill turns a Linux Docker container (`linuxserver/webtop:ubuntu-xfce`)
into an agent-drivable Tauri 2 desktop sandbox. The user can watch the
container's desktop in a browser tab; you drive the app inside it through
`devbox.sh`: launch it, screenshot it, simulate clicks and keys, read logs,
inspect state, without asking the user to paste text or screenshots.

## Setup assumed by this skill

`DEVBOX` is the directory that holds `devbox.sh` (a clone of the tauri-devbox
repo, or a copy of it inside the project, e.g. `./.devbox`). The project is
described by environment variables (full list in the tauri-devbox README):

```bash
export DEVBOX_REPO=/abs/path/to/the/project    # default: git root of the cwd
export DEVBOX_APP_DIR=apps/desktop             # dir with src-tauri/, relative to the repo (default ".")
export DEVBOX_PM=pnpm                          # pnpm|npm|yarn|bun (default: from the lockfile)
export DEVBOX_WINDOW='My App'                  # window title regex used by `focus`
```

If the user has not set these up, ask for the app directory and the window
title once, then export them in every Bash call (the shell does not persist
between calls).

## When to invoke

- The user asks to run, debug or e2e-test the desktop app, to take a
  screenshot of it, to click or type in it, or to read its logs.
- The user reports a desktop-only bug (CSP, IPC, signer, OS keyring, native
  dialogs, file system access, ...).
- The user wants to scaffold a Tauri 2 app that boots on Linux without the
  keyring / Secret Service / Xvfb papercuts.

You do not need to explain the devbox to the user. Just use it.

## Architecture in one diagram

```
 HOST ─────────────────────────────────────────────────────────────────────┐
   Browser tab ── http://localhost:3300 (or https://<host>:3301) ──┐        │
        ▲                                                          │        │
        │ user watches / drives with mouse + keyboard              ▼        │
        │                  ┌──────────────────────────────────────────────┐ │
        │                  │ Container (linuxserver/webtop)               │ │
        │                  │   Xvfb :1  <── DISPLAY                       │ │
        │                  │   XFCE 4 (panel + xfwm4 + xfdesktop)         │ │
        │                  │   dbus session bus                           │ │
        │                  │   gnome-keyring (Secret Service)             │ │
        │                  │   your Tauri app (launched by `tauri dev`)   │ │
        │                  └──────────────────────────────────────────────┘ │
        └──── docker exec ──── you (the agent), via devbox.sh               │
   The project is bind-mounted at the same absolute path in the container.  │
 ───────────────────────────────────────────────────────────────────────────┘
```

You see the same display with `xwd -root` (via `devbox.sh shot`) and inject
input with `xdotool`.

## Quick start

```bash
# 0. (once) Bring the devbox up and install the toolchain inside it.
bash $DEVBOX/devbox.sh up
bash $DEVBOX/devbox.sh bootstrap         # Node, Rust, tauri-cli, WebKit libs, keyring, xdotool (~8 min)

# 1. Launch the app in the background. Logs: /tmp/devbox-logs/tauri-dev.log in the container.
bash $DEVBOX/devbox.sh tauri

# 2. Verify the window came up.
bash $DEVBOX/devbox.sh shot              # writes /tmp/devbox-screen.png

# 3. Drive the UI.
bash $DEVBOX/devbox.sh inspect           # windows + active focus + resolution
bash $DEVBOX/devbox.sh focus 'My App'
bash $DEVBOX/devbox.sh click 640 400     # x,y on the Xvfb display
bash $DEVBOX/devbox.sh key Return
bash $DEVBOX/devbox.sh type 'hello'

# 4. Read the dev server / Rust logs whenever something goes wrong.
bash $DEVBOX/devbox.sh tauri:logs 200

# 5. Reset between scenarios.
bash $DEVBOX/devbox.sh tauri:stop
DEVBOX_WIPE_PATHS='.local/share/com.example.app*' bash $DEVBOX/devbox.sh state:wipe
bash $DEVBOX/devbox.sh tauri
```

The `Read` tool renders PNGs natively: after `shot`, `Read /tmp/devbox-screen.png`
gives you the visual state of the app.

## Operations cheat sheet

### Container lifecycle

| Need                                                 | Command                                  |
|------------------------------------------------------|------------------------------------------|
| Cold start (waits for the X display)                 | `bash $DEVBOX/devbox.sh up`              |
| Restart (keeps volumes; clears X-server zombies)     | `bash $DEVBOX/devbox.sh reset`           |
| Stop, keep volumes                                   | `bash $DEVBOX/devbox.sh down`            |
| Wipe everything (DELETES the home volume)            | `docker volume rm <container>_home` after `down` |
| Interactive shell as the unprivileged user           | `bash $DEVBOX/devbox.sh shell`           |

### Tauri

| Need                                                  | Command                                    |
|-------------------------------------------------------|--------------------------------------------|
| Start `tauri dev` (background)                        | `bash $DEVBOX/devbox.sh tauri [args]`      |
| Build the frontend once, run without dev server/watch | `bash $DEVBOX/devbox.sh tauri:static`      |
| Stop                                                  | `bash $DEVBOX/devbox.sh tauri:stop`        |
| Last N lines of merged stdout/stderr                  | `bash $DEVBOX/devbox.sh tauri:logs 200`    |

`tauri` runs `<pm> tauri dev` (plus `DEVBOX_TAURI_ARGS`, e.g. `--features devtools`)
with `DISPLAY` and a Secret-Service-bearing `DBUS_SESSION_BUS_ADDRESS` already
exported and nvm + cargo in `PATH`. The log lives inside the container so it
survives the detached `docker exec`.

### Visual + input

| Need                                  | Command                                       |
|---------------------------------------|-----------------------------------------------|
| Screenshot the full display           | `bash $DEVBOX/devbox.sh shot [path.png]`      |
| List windows + focused one            | `bash $DEVBOX/devbox.sh inspect`              |
| Focus a window by title regex         | `bash $DEVBOX/devbox.sh focus 'My App'`       |
| Click at display coordinates          | `bash $DEVBOX/devbox.sh click 640 400`        |
| Type into the focused window          | `bash $DEVBOX/devbox.sh type 'hello'`         |
| Send a keysym (with modifiers)        | `bash $DEVBOX/devbox.sh key 'ctrl+r'`         |
| Open the WebKit Inspector (devtools build) | `bash $DEVBOX/devbox.sh key F12` after focus |

The Xvfb display is the one the user sees, so the screenshot is exactly the
click target. Take a `shot`, read it, compute coordinates from it.

### State surgery

| Need                                                     | Command                                            |
|----------------------------------------------------------|----------------------------------------------------|
| Remove app data (DB, settings) to reset onboarding       | `DEVBOX_WIPE_PATHS='<paths under /config>' bash $DEVBOX/devbox.sh state:wipe` |
| Remove the container's gnome-keyring files               | `bash $DEVBOX/devbox.sh keyring:wipe`              |
| Reset stuck XFCE state (duplicated panel/desktop)        | `bash $DEVBOX/devbox.sh xfce:reset`                |

App data lives under the container user's HOME (`/config`), e.g.
`/config/.local/share/<bundle-identifier>/`.

## How to read the WebKit console

Tauri / WebKitGTK does **not** pipe `console.log/info/warn/error` to the
process stdout; they go to the WebKit Inspector only. In order of preference:

1. **Screenshot.** Look for inline error text in the UI (banners, toasts).
   Most user-facing errors surface this way.
2. **Rust-side `tracing` / `log` output.** Anything emitted in
   `src-tauri/src/**` lands in `tauri:logs`. For an IPC bug that is where the
   real stack lives. Search for `ERROR`, `panicked`, or your command name.
3. **Vite messages.** Same log file: HMR updates, port conflicts, TypeScript
   errors.
4. **A webview-to-Rust side channel.** If the app exposes a
   `#[tauri::command] fn dev_log(message: String)`, instrument the frontend
   to call it and the message appears in `tauri:logs`. Worth adding to a dev
   build when you debug a lot.
5. **The WebKit Inspector** (`key F12` on a devtools build). Canonical for
   humans, weak for agents: the panel is hard to read from a screenshot.

## E2E test patterns

Compose flows from the primitives above:

```bash
bash $DEVBOX/devbox.sh focus 'My App'
bash $DEVBOX/devbox.sh shot /tmp/before.png        # baseline; read it, find coordinates
bash $DEVBOX/devbox.sh click <x> <y>
# Wait for the app to react by polling the log, not with fixed sleeps:
until bash $DEVBOX/devbox.sh tauri:logs 100 | grep -q '<expected log line>'; do sleep 2; done
bash $DEVBOX/devbox.sh shot /tmp/after.png
```

The first compile takes a while and webview render times vary, so poll
(`until ...; do sleep 2; done`, or the `Monitor` tool) instead of sleeping a
fixed time. Prefer asserting on a Rust log line over pixel-diffing
screenshots; screenshots are evidence for the final report, not control flow.

## Adapting to a project

Everything project-specific is an environment variable, so a new project needs
no edits: set `DEVBOX_REPO`, `DEVBOX_APP_DIR`, `DEVBOX_PM`, `DEVBOX_WINDOW`,
and if needed `DEVBOX_TAURI_ARGS`, `DEVBOX_TAURI_CMD`, `DEVBOX_DEV_PORT` (the
port your Vite dev server uses; default 1420), `DEVBOX_WIPE_PATHS`,
`DEVBOX_PASSTHROUGH` (names of host env vars to forward into the container,
e.g. `VITE_API_URL`), `DEVBOX_CONTAINER` (one box per project).

**Keyring.** A headless container has no graphical prompter, so the first
write to a *new* gnome-keyring collection can block forever. If your app uses
the `keyring` crate, give dev builds a file-based fallback (compile it in
only under `debug_assertions` or a feature flag, and have it read a marker
file in `$HOME`), or accept the troubleshooting entries below. Never ship such
a fallback in a release build.

## Troubleshooting (known papercuts in this stack)

Match the symptom and apply the fix; do not re-investigate.

### `panic: Failed to initialize GTK ... Maximum number of clients reached`

Xvfb has a default 256-client limit. Every `tauri dev` cycle leaves a few
WebKit connections that do not release cleanly, and repeated `xfce4-panel` /
`xfdesktop` launches stack up `xfce4-session` instances that each open another
batch. It is not WebKit zombies (`ps` is clean); it is the X server's client
table. Plan at most two launches between resets.

Fix: `devbox.sh reset` (restarts the container, volumes preserved).
Never `pkill -x WebKitWebProces`: the truncated name matches the LIVE web
process of the running app.

### `keyring: ... org.freedesktop.secrets was not provided`

No Secret Service on D-Bus. Either:

a) **A dev-only file-based keyring fallback in the app** (see "Adapting to a
   project"): create its marker file in the container, as user `abc`.

b) **The real gnome-keyring path.** `run-tauri.sh` and `devbox.sh tauri`
   autospawn gnome-keyring through the D-Bus activation file that the
   `gnome-keyring` package (installed by `bootstrap`) ships. If a write still
   fails, see the next entry.

### `keyring: Did not receive a reply` (gnome-keyring is up)

gnome-keyring is running but no `default` / `login` collection exists, so the
next write waits for a prompter (`gcr-prompter`) that cannot render in a
headless XFCE without polkit and seahorse. Use the file fallback, or
pre-create the collection by piping an empty passphrase to
`gnome-keyring-daemon --login`. `keyring:wipe` resets the keyring files.

### Everything renders at 2x (text huge, layouts stacking, ~512 CSS px wide)

XFCE's `xfsettingsd` in the webtop image can ship `Xft/DPI = 192`, and
WebKitGTK scales the page by 2: the 1024x768 display becomes a ~512-px CSS
viewport, responsive layouts collapse and screenshots do not show real desktop
proportions. Fix (per container lifetime):

```bash
docker exec --user abc -e DISPLAY=:1 "${DEVBOX_CONTAINER:-tauri-devbox}" bash -c \
  'xfconf-query -c xsettings -p /Xft/DPI -s 96; pkill xfsettingsd; echo "Xft.dpi: 96" | xrdb -merge'
bash $DEVBOX/devbox.sh tauri:stop && bash $DEVBOX/devbox.sh tauri   # relaunch to pick it up
```

`devbox.sh reset` restarts the container and brings the 192 back: re-apply.

### Tauri starts, but the WebView is blank / pure white

Vite is still booting, or the webview was created before Vite listened on the
dev port. Wait 5-10 s and `shot` again. If it stays blank past 30 s:
`tauri:logs 100` and look for Vite errors (port in use, syntax error); if a
stale Vite holds the port, `tauri:stop` then `tauri`.

### `Port 1420 is already in use`

A stale Vite from a prior session. `tauri:stop` clears it. If a child escaped
`pkill`: `docker exec --user abc <container> bash -c 'fuser -k 1420/tcp || true'`
(use your `DEVBOX_DEV_PORT`).

### Banner shows `ERR: [object Object]` instead of a real message

The frontend's catch block calls `String(e)` on an IPC rejection that is a
plain object. On the Rust side the command returned an `Err(...)` whose enum
has a tuple variant under `#[serde(tag = "kind")]`; that combination cannot
serialise and Tauri falls back to a stub. The same bug shows as
`cannot serialize tagged newtype variant ... containing a string`. Fix:
convert the tuple variants to struct variants (`Storage(String)` ->
`Storage { message: String }`).

### The app reloads / goes blank every few seconds

Another tool or session is editing files in linked workspace packages in the
same checkout; Vite sees them as dependencies, invalidates the entry module,
and any one-time bootstrap code runs twice. Use `devbox.sh tauri:static`: it
builds the frontend once into the container (`/tmp/devbox-dist`) and runs
Tauri with `--no-watch` and a config override (`devUrl: null`), so nothing
outside your own relaunch touches the app. Re-run it after a source change.
Forward build-time variables with `DEVBOX_PASSTHROUGH`, or replace the build
with `DEVBOX_STATIC_BUILD_CMD`.

### The app aborts the moment a native dialog opens: `Gtk:ERROR ... ensure_surface_for_gicon: assertion failed`

Full line: `Failed to load /usr/share/icons/.../image-missing.png: Loader process
exited early` followed by `Bail out!`: the process is gone, not hung. It
happens on save/open dialogs (`tauri-plugin-dialog`, `<input type="file">`),
never in the webview.

Not an app bug. On Ubuntu 25.x `gdk-pixbuf` ships no PNG loader; every format
but SVG goes through `glycin`, which runs its loader inside `bwrap`. Docker's
default AppArmor profile denies the mounts bwrap needs
(`bwrap: Failed to make / slave: Permission denied`), the icon fails to load,
and GTK treats that as a fatal assertion. Fix (already in
`docker-compose.yml`): `security_opt: [seccomp:unconfined, apparmor:unconfined]`.
Verify with:

```bash
docker exec --user abc <container> bash -c \
  'bwrap --unshare-all --die-with-parent --ro-bind /usr /usr --dev /dev \
     --symlink /usr/lib /lib --symlink /usr/lib64 /lib64 /usr/bin/true; echo $?'
```

`0` means dialogs work; anything else and any dialog kills the app.

### After `docker compose up -d --force-recreate`, cargo fails to link

`rust-lld: error: unable to find library -lpangocairo-1.0` (and friends). A
recreate rebuilds the container from the image; `bootstrap`'s apt packages
live in the container filesystem, not in the `/config` volume, so only the
home directory survives. Re-run `devbox.sh bootstrap` (~8 min; it also
reinstalls dependencies in the mounted project, so not while another session
is mid-build). Prefer `devbox.sh reset` (restart, not recreate) unless you
changed `docker-compose.yml`.

### The dialog window is pure black but the app is alive

Expected under Xvfb + llvmpipe: the GTK dialog's title bar renders (check
`inspect` for the dialog's title) but its content does not. Drive it blind;
the widgets work. On a save dialog the Name entry has focus, so
`type '<path>'` + `key Return` saves. On an open dialog press `ctrl+l` first
for the location bar. GTK preselects the file name **without** its extension,
so typing `foo.ext` into a `*.ext` dialog yields `foo.ext.ext`: that is the
harness, not the app.

### Input papercuts

The window moves between y=0 and y~27/46 across launches: take a `shot`
before every click and do not reuse coordinates. `key Return` does not always
activate the default button; click it instead. Text typed with `type` lands
in the focused field.

## Reusable patterns

- **Visual proof.** End a task with a final `shot` and point to the file in
  your reply ("see `/tmp/after-fix.png`").
- **Lockstep frontend loop.** `Edit`, wait ~5 s for Vite HMR (it logs
  `hmr update <file>` to `tauri:logs`), `shot`. No restart needed.
- **Rust changes recompile.** `tauri dev` rebuilds on save (`Compiling ...`
  then `Finished` in `tauri:logs`, 5-25 s); the webview reloads by itself.
- **No orphaned dev servers.** `devbox.sh tauri` already stops a previous run;
  raw `docker exec` launches bypass that, so prefer the script.

## Files

| File                 | Role                                                                     |
|----------------------|--------------------------------------------------------------------------|
| `docker-compose.yml` | The container definition (Xvfb + XFCE + browser desktop stream).         |
| `bootstrap.sh`       | One-shot installer, run inside the container once after `up`.            |
| `run-tauri.sh`       | Launcher that wires DISPLAY + D-Bus + nvm + cargo before `tauri dev`.    |
| `devbox.sh`          | Host-side control surface. **The primary interface of this skill.**      |
| `lib.sh`             | Shared settings helpers (package manager, app dir).                      |

## Out of scope

- iOS / Android (use the mobile toolchain).
- macOS or Windows builds: produced by CI on real macOS/Windows runners; the
  devbox is Linux-only.
- Release builds. `--features devtools`-style flags are for dev only.

If you hit a recurring failure that is not listed here, add it: this file is
the changelog of every footgun the stack has fired.
