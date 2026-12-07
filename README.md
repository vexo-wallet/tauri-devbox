# tauri-devbox

A Linux devbox in Docker (Xvfb + XFCE + WebKit2GTK) to **launch, screenshot,
drive and read the logs of a Tauri 2 app** from the command line, with a
ready-made skill so an AI coding agent such as Claude Code can do it for you.

## The problem

Tauri apps behave differently per OS (WebKitGTK on Linux, WebView2 on Windows,
WKWebView on macOS), and "it only breaks on Linux" bugs are hard to reproduce
on a Mac or on a CI box with no display. Running the app on a desktop you
cannot see also stops an agent from looking at it. Getting a headless Linux
session to run a Tauri app at all means solving the same papercuts every time:

- gnome-keyring / Secret Service has no prompter, so the first keyring write hangs;
- Xvfb runs out of clients ("Maximum number of clients reached");
- several D-Bus session buses exist and only one owns the Secret Service;
- GTK dialogs abort the whole process under Docker's AppArmor profile;
- WebKit renders at 2x because XFCE ships a 192 DPI setting;
- the dev server fights other tools editing the same checkout.

This repo packages the container, the launcher and the control script that
solve them, plus a troubleshooting matrix. It works for any Tauri 2 project:
the app directory, package manager, window name and ports are settings.

## What you get

| File | Role |
|---|---|
| `docker-compose.yml` | `linuxserver/webtop:ubuntu-xfce` container with your project bind-mounted at the same absolute path |
| `docker-compose.nvidia.yml` | optional override for NVIDIA GPU passthrough (CDI) |
| `bootstrap.sh` | installs Node (nvm), your package manager, Rust, tauri-cli, WebKit/GTK libs, gnome-keyring, xdotool, imagemagick inside the container |
| `run-tauri.sh` | runs `tauri dev` inside the container with `DISPLAY`, the right D-Bus session, nvm and cargo wired |
| `devbox.sh` | the host-side control surface: `up`, `tauri`, `shot`, `click`, `key`, `type`, `focus`, `inspect`, `tauri:logs`, ... |
| `lib.sh` | shared settings helpers |
| `skill/SKILL.md` | the Claude Code skill: workflow, e2e patterns and the full troubleshooting matrix |

## Requirements

Docker with the Compose plugin, bash, and a Tauri 2 project on the host.
The first `bootstrap` takes roughly 8-10 minutes (apt packages, Rust,
`cargo install tauri-cli`); afterwards the home volume keeps nvm, cargo and
caches. Linux and macOS hosts work; the container is x86-64/arm64 Linux.

## Quickstart

```bash
git clone <this repo> ~/tools/tauri-devbox
cd /path/to/your/tauri/project

export DEVBOX_REPO="$PWD"                  # absolute path of the project (default: git root of cwd)
export DEVBOX_APP_DIR=apps/desktop         # directory that holds src-tauri/ (default: ".")

D=~/tools/tauri-devbox/devbox.sh
bash $D up                                 # start the container
bash $D bootstrap                          # one time: toolchain + project dependencies
bash $D tauri                              # `<pm> tauri dev` in the background
bash $D tauri:logs 100                     # dev server + Rust logs
bash $D shot /tmp/app.png                  # screenshot of the whole display
bash $D inspect                            # windows, focus, resolution
bash $D focus 'My App'                     # raise a window by title (regex)
bash $D click 640 400
bash $D type 'hello'
bash $D key Return
```

Watch the desktop in a browser: `http://localhost:3300` (plain HTTP, only from
the host) or `https://localhost:3301` (self-signed certificate).

You can also copy `docker-compose.yml`, the scripts and `lib.sh` into your
project as `.devbox/` and call `bash .devbox/devbox.sh`. The scripts find
each other through their own directory.

## Configuration

Everything is an environment variable with a default.

| Variable | Default | Meaning |
|---|---|---|
| `DEVBOX_REPO` | git root of the cwd | project root; mounted at the same absolute path in the container |
| `DEVBOX_APP_DIR` | `.` | the Tauri app directory (with `src-tauri/`), relative to the repo or absolute |
| `DEVBOX_PM` | from the lockfile, else `npm` | `pnpm`, `npm`, `yarn` or `bun` |
| `DEVBOX_TAURI_CMD` | `<pm> tauri dev` | replaces the whole dev command |
| `DEVBOX_TAURI_ARGS` | empty | extra args for `tauri dev`, e.g. `--features devtools --config src-tauri/tauri.dev.conf.json` |
| `DEVBOX_WINDOW` | empty | default title regex for `focus` |
| `DEVBOX_PROC` | empty | extra process name `tauri:stop` should kill (your app binary) |
| `DEVBOX_CONTAINER` | `tauri-devbox` | container name; also the compose project name, so use one per project |
| `DEVBOX_DISPLAY` | `:1` | X display inside the container |
| `DEVBOX_NODE_VERSION` | `22` | Node version installed by `bootstrap` |
| `DEVBOX_PNPM_VERSION` | `9` | pnpm version installed by `bootstrap` when `DEVBOX_PM=pnpm` |
| `DEVBOX_SKIP_INSTALL` | unset | set to skip the project `<pm> install` during `bootstrap` |
| `DEVBOX_STATIC_BUILD_CMD` | `<pm exec> vite build --mode development --outDir /tmp/devbox-dist --emptyOutDir` | frontend build used by `tauri:static` (must write to `/tmp/devbox-dist`) |
| `DEVBOX_PASSTHROUGH` | empty | space-separated names of host env vars to forward into the container commands (e.g. `VITE_API_URL`) |
| `DEVBOX_WIPE_PATHS` | empty | paths/globs under `/config` that `state:wipe` deletes |
| `DEVBOX_BIND` | `127.0.0.1` | host address the ports bind to |
| `DEVBOX_VNC_HTTP_PORT` / `DEVBOX_VNC_HTTPS_PORT` | `3300` / `3301` | browser desktop ports |
| `DEVBOX_DEV_PORT` / `DEVBOX_HMR_PORT` | `1420` / `1421` | Vite dev server and HMR ports (Tauri's defaults) |
| `DEVBOX_NVIDIA` | unset | set to add `docker-compose.nvidia.yml` |
| `DEVBOX_PUID` / `DEVBOX_PGID` | `1000` / `1000` | uid/gid of the container user; match your host user so files in the mount stay yours |

`tauri:static` builds the frontend once and runs Tauri with `--no-watch` and
no dev server. Use it when other tools edit linked packages in the same
checkout and keep triggering HMR reloads.

## Commands

`bash devbox.sh` with no argument prints the list:
`up`, `down`, `reset`, `shell`, `bootstrap`, `tauri`, `tauri:static`,
`tauri:stop`, `tauri:logs`, `shot`, `click`, `key`, `type`, `focus`,
`inspect`, `state:wipe`, `keyring:wipe`, `xfce:reset`.

## Use it from Claude Code

`skill/SKILL.md` is a Claude Code skill. Install it either per user or per
project:

```bash
# for every project of the current user
mkdir -p ~/.claude/skills/tauri-devbox
cp skill/SKILL.md ~/.claude/skills/tauri-devbox/SKILL.md

# or for one project only (commit it to share it with the team)
mkdir -p /path/to/project/.claude/skills/tauri-devbox
cp skill/SKILL.md /path/to/project/.claude/skills/tauri-devbox/SKILL.md
```

Use `ln -s` instead of `cp` to keep it in sync with a clone of this repo.
Then tell Claude where the scripts live, for example in the project's
`CLAUDE.md`:

```
The tauri-devbox scripts are in ~/tools/tauri-devbox (DEVBOX=~/tools/tauri-devbox).
Set DEVBOX_REPO, DEVBOX_APP_DIR=apps/desktop and DEVBOX_WINDOW='My App' before calling devbox.sh.
```

Claude then loads the skill when you ask it to launch, debug, screenshot or
e2e-test the desktop app, and drives everything through `devbox.sh`.

## Troubleshooting

The full matrix (symptom, cause, fix) lives in
[`skill/SKILL.md`](skill/SKILL.md) and reads fine without an agent. Topics:
Xvfb "Maximum number of clients", Secret Service / keyring hangs, 2x rendering,
blank WebView, port already in use, `ERR: [object Object]` from serde-tagged
enums, HMR reload loops, GTK dialog aborts under AppArmor, link errors after a
container recreate, black dialogs, input quirks.

## Security notes

- Ports are bound to `127.0.0.1` by default. The browser desktop has **no
  password**: anyone who can reach the port controls the container. To use it
  from another machine, set `DEVBOX_BIND=0.0.0.0` only on a private network
  (VPN, Tailscale) or add `CUSTOM_USER` / `PASSWORD` to the service
  environment (see the webtop image docs). Never expose it to the internet.
- The container runs with `seccomp:unconfined` and `apparmor:unconfined`.
  WebKit and GTK need it (see the comments in `docker-compose.yml`). It is a
  development box: do not run untrusted code in it.
- Only the project directory (read-write) and this repo's scripts (read-only)
  are mounted. `state:wipe` refuses paths outside `/config`.
- Report vulnerabilities privately: see [SECURITY.md](SECURITY.md).

## Limitations

- Linux WebKitGTK only; it does not reproduce WebView2 or WKWebView bugs.
- Under Xvfb with software rendering (llvmpipe) GPU-dependent and GTK dialog
  contents may render black; the widgets still work. NVIDIA passthrough is
  optional.
- The webtop image is not pinned (`:ubuntu-xfce`), and its browser-stream
  software changed between versions (KasmVNC, then Selkies), so `up` waits for
  the X display rather than a stream log line. Pin a digest if you need
  reproducibility.
- The apt packages installed by `bootstrap` live in the container filesystem:
  `docker compose up --force-recreate` loses them (run `bootstrap` again);
  `devbox.sh reset` does not.
- Tested with the pnpm/npm layouts of a monorepo app; yarn and bun branches
  are straightforward but less exercised.
- Not a CI tool: it is meant for interactive and agent-driven debugging.

## Development

CI runs ShellCheck on the scripts, `docker compose config` on the compose
files, and a gitleaks scan. Locally:

```bash
for f in *.sh; do bash -n "$f"; done
shellcheck -x lib.sh devbox.sh bootstrap.sh run-tauri.sh
DEVBOX_REPO=/tmp docker compose config --quiet
```

---

Maintained by Vexo Wallet — https://vexowallet.com

License: MIT (see [LICENSE](LICENSE)).
