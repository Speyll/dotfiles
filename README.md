# dotfiles

https://github.com/user-attachments/assets/af7c5c6d-4fd9-4593-8aca-849429e90dce

My personal Linux setup running **Niri** on Wayland.

I like keeping things minimal. Small applications, simple configs, a few scripts to glue everything together. No desktop environment, no unnecessary services, no dotfiles manager (just the small `install.sh` in this repo). Just the things I actually use.

Most of the setup follows **Porcelain**, It gives the desktop a consistent look without making every application feel the same. Everything fits together, but each app keeps its native feel, no extra theme gtk use their default adwaita and qt apps use fusion.

## Setup

| | |
|---|---|
| Compositor | Niri |
| Terminal | Foot |
| Shell | Bash |
| Bar | Waybar |
| Launcher | Fuzzel |
| Notifications | fnott |
| Editor | Neovim |
| Multiplexer | tmux |
| Lock screen | swaylock |
| Idle management | swayidle |
| Audio | PipeWire / WirePlumber |
| File manager | PCManFM-Qt |
| Browser | Firefox |
| Media | mpv / imv |
| Wallpaper | swaybg / mpvpaper |
| Settings | speshell-settings (`~/.config/session.env`) |

## Porcelain


![grim](https://raw.githubusercontent.com/Speyll/moire/refs/heads/main/backup/still/rice/grim.avif)

**Porcelain, Balanced Dark**

A dark charcoal palette with soft neutral tones and muted accents. Dusty cyan is the main accent, with a few warmer colours used where they make sense.

I use it across the desktop so the terminal, editor, launcher, notifications and GUI applications feel like parts of the same setup. Nothing too colourful or distracting.

## Usage

No dotfiles manager. The repository mirrors `$HOME`. Run `./install.sh` to deploy it: it auto-discovers every file, copies it to the same relative path under `$HOME` (no per-file manifest to maintain), applies the few exceptions below, and regenerates the Niri session fragment. Options: `--dry-run`, `--check` (report drift), `--doctor` (OS + dependency check, with the exact install command for your distro), `--deps` (offer to install missing required packages via sudo), `--extras` (also run the fonts/cursors clone scripts), `--firefox` (also enable Firefox's legacy stylesheet pref in `user.js`). A display-manager session entry ships in `.local/share/wayland-sessions/speyll.desktop`; if your DM ignores user session dirs, copy it to `/usr/share/wayland-sessions/` with sudo. Manual copying still works, subject to the exceptions:

- `qt5ct.conf`, `qt6ct.conf` and the PipeWire EQ configs (20/30/40) contain `@HOME@` placeholders — only `install.sh` expands them.
- `.local/share/icons/breeze-dark/index.theme` is a local override of the system Breeze Dark index: it drops the monochrome `@2x`/`@3x` directories and marks `mimetypes/22` fixed-size so Qt's high-DPI icon lookup selects the unscaled color SVGs. Refresh it from `/usr/share/icons/breeze-dark/index.theme` if `breeze-icons` changes its index.
- Firefox: copy `chrome/userChrome.css` into your profile's `chrome/` directory (`install.sh` does this when it finds a profile) and enable `toolkit.legacyUserProfileCustomizations.stylesheets` in `about:config`.
- `.local/bin/*` need their executable bits.
- Runtime state and machine-local files (`recent-files.conf`, `gtkfilechooser.ini`, `session.local.env`, `outputs.local.kdl`, `niri/session.kdl`) are excluded and gitignored.
- Upgrading an existing install: `install.sh` copies but never deletes, so remove configs that are no longer shipped (old Hypr lock/idle files and `~/.local/bin/autostart-services`, DMS/Noctalia Niri fragments, Waybar `style-*.css`) and relogin so stale daemons are not left running.

To launch niri I use `start-comp` (see `~/.local/bin/start-comp`). It regenerates `~/.config/niri/session.kdl` from `session.env` at login, so hand-edits to `session.env` are picked up without running the settings UI. That fragment is machine-generated and untracked; `config.kdl` includes it optionally, so a fresh clone still starts on niri defaults.

Session settings (wallpaper, cursor, keyboard, audio, night light, network, bluetooth) live in `.config/session.env`. Edit that file directly or run `speshell-settings` (also in the `fuzz-launcher` menu): the terminal UI writes the same file and can apply most changes live.

Check the machine-specific paths before copying, especially monitor names, the headphone EQ profile path, the wallpaper folder, night-light mode/temperature in `session.env` and coordinates in `session.local.env`.

Neovim needs >= 0.12 (the treesitter config tracks the `main` branch); plugin versions are pinned by `lazy-lock.json` (treesitter parsers themselves install at their latest compatible revision and are not pinned).

## Session and distros

`start-comp` is the Niri session launcher: it exports the session contract (`XKB_DEFAULT_LAYOUT`, `XKB_DEFAULT_OPTIONS`, `XCURSOR_THEME`, `XCURSOR_SIZE`, `XDG_CURRENT_DESKTOP`, `XDG_SESSION_TYPE`), syncs the generated `niri/session.kdl` fragment and execs `niri-session` (which imports the environment into systemd/D-Bus, falling back to `niri --session` when neither systemd nor dinit is available). Everything compositor-specific lives under `.config/niri/`; the rest (Waybar, Foot, Fuzzel, fnott, GTK/Qt, Porcelain, scripts) is plain XDG configuration and stays usable if you later write a session config for another compositor yourself.

`~/.local/bin/autostart` is started from niri's `spawn-at-startup`; it sets up D-Bus activation, keyring, cursor settings, the polkit agent, the session services (Foot server, night light, fnott, clipboard history, `swayidle`, Waybar, OpenRGB, optional PipeWire) and finally the wallpaper. Idle/lock uses `swayidle` (`~/.config/swayidle/config`) + `swaylock` (`~/.config/swaylock/config`), with `~/.local/bin/lock-screen` capturing a blurred, dimmed screenshot of each output as the lock backdrop (needs `grim` and ImageMagick; plain swaylock if unavailable): dim after 3 minutes, lock via `loginctl lock-session` after 5, monitors off after 10.

Night light (`NIGHT_LIGHT` in `session.env`, implemented by `~/.local/bin/night-light`): `auto` follows sunrise/sunset from coordinates in `session.local.env`, falling back to your system timezone via `zone.tab` (logged as an error when neither resolves); `schedule` uses fixed local `NIGHT_LIGHT_START`/`END` times; `on` is always warm; `off` disables it everywhere. Coordinates are never hardcoded. Settings are validated before replacing a running `wlsunset`, and it is started detached so closing the settings terminal does not kill it.

Support tiers:

| Tier | Systems | Expectation |
|---|---|---|
| 1 | Linux + systemd + glibc (Arch/CachyOS tested, Fedora expected) | Full setup |
| 2 | Linux non-systemd / musl (Void) | Nearly full; manual PipeWire path when `AUDIO=true` |
| 3 | FreeBSD | Best effort; the Niri session files are inert, a few helpers are Linux-only (noted in their headers) |

Core packages by distro (names as of writing; `--doctor` prints the exact command for your distro; `util-linux` provides the optional `flock`/`setsid`):

| Command | Arch / CachyOS | Fedora | Void | FreeBSD |
|---|---|---|---|---|
| compositor | `niri` | `niri` | `niri` | `niri` |
| `foot` | `foot` | `foot` | `foot` | `foot` |
| `fuzzel` | `fuzzel` | `fuzzel` | `fuzzel` | `fuzzel` |
| `fnott` | `fnott` | `fnott` | `fnott` | `fnott` |
| `wl-paste` | `wl-clipboard` | `wl-clipboard` | `wl-clipboard` | `wl-clipboard` |
| `dbus-update-activation-environment` | `dbus` | `dbus-tools` | `dbus` | `dbus` |
| `flock`, `setsid` | `util-linux` | `util-linux` | `util-linux` | (base) |
| `git` | `git` | `git` | `git` | `git` |

## Changing the Porcelain palette

`.config/porcelain/palette.css` is canonical only for CSS consumers (GTK3/4 via `colors.css` imports, Waybar — those update live, libadwaita included). To change just the accent, run `porcelain-accent <new-hex>`: it replaces the current accent value in `palette.css` and every hardcoded copy below (including installed Firefox profile copies and the swaylock config), then reload/restart the non-CSS consumers. It edits the deployed config — with copy-mode installs, point `XDG_CONFIG_HOME` at this repo's `.config` so the change persists here. For a full palette redesign, edit `palette.css` and update the same values in:

- `.config/foot/colors.ini`, `.config/fuzzel/colors.ini`, `.config/fnott/fnott.ini`
- `.config/tmux/tmux.conf`, `.config/imv/config`, `.config/swaylock/config`
- `.local/bin/lock-screen` (backdrop tint matches swaylock's background)
- `.config/niri/layout.kdl`
- `.config/qt5ct/colors/porcelain.conf`, `.config/qt6ct/colors/porcelain.conf`
- `.config/nvim/lua/speyll/palette.lua` (consumed by the colorscheme and hardline plugins; hardline's cterm numbers for non-accent roles live in `nvim-hardline.lua`)
- `.config/mozilla/firefox/chrome/userChrome.css` (the `--porcelain-*` block in `:root`; note `--porcelain-hover` is a derived value not in `palette.css`)
- `.local/bin/fuzz-launcher` (wvkbd colors)

Use whatever you find useful.
