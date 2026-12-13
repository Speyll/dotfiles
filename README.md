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
| Bar | Waybar (`WAYBAR_STYLE` in `session.env`) |
| Launcher | Fuzzel |
| Notifications | fnott |
| Editor | Neovim |
| Multiplexer | tmux |
| Lock screen | Hyprlock |
| Idle management | Hypridle |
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

No dotfiles manager. The repository mirrors `$HOME`. Run `./install.sh` to deploy it: it auto-discovers every file, copies it to the same relative path under `$HOME` (no per-file manifest to maintain), applies the few exceptions below, and regenerates the Niri session fragment. Options: `--dry-run`, `--link` (symlink instead of copy), `--check` (report drift), `--doctor` (OS + dependency check, with the exact install command for your distro), `--deps` (offer to install missing required packages via sudo), `--extras` (also run the fonts/cursors clone scripts), `--firefox` (also enable Firefox's legacy stylesheet pref in `user.js`). A display-manager session entry ships in `.local/share/wayland-sessions/speyll.desktop`; if your DM ignores user session dirs, copy it to `/usr/share/wayland-sessions/` with sudo. Manual copying still works, subject to the exceptions:

- `qt5ct.conf`, `qt6ct.conf` and the PipeWire EQ config contain `@HOME@` placeholders — only `install.sh` expands them.
- Firefox: copy `chrome/userChrome.css` into your profile's `chrome/` directory (`install.sh` does this when it finds a profile) and enable `toolkit.legacyUserProfileCustomizations.stylesheets` in `about:config`.
- `.local/bin/*` and `.config/hypr/scripts/*.sh` need their executable bits.
- Runtime state files (`recent-files.conf`, `gtkfilechooser.ini`) are excluded and gitignored.

To launch niri (or any wayland standalone compositor really) I do `start-comp niri-session` you should check the start-comp script in ~/.local/bin if interessed. It regenerates `niri/session.kdl` from `session.env` at login, so hand-edits to `session.env` are picked up without running the settings UI.

Session settings (wallpaper, bar, cursor, keyboard, audio, night light, network, bluetooth) live in `.config/session.env`. Edit that file directly or run `speshell-settings`: the terminal UI writes the same file and can apply most changes live.

Check the machine-specific paths before copying, especially monitor names, the headphone EQ profile path, the wallpaper folder, night-light mode/temperature in `session.env` and coordinates in `session.local.env`.

Neovim needs >= 0.12 (the treesitter config tracks the `main` branch); plugin versions are pinned by `lazy-lock.json` (treesitter parsers themselves install at their latest compatible revision and are not pinned).

## Compositors and distros

`start-comp` is the plug point: it exports the session contract — `XKB_DEFAULT_LAYOUT`, `XKB_DEFAULT_OPTIONS`, `XCURSOR_THEME`, `XCURSOR_SIZE`, `XDG_CURRENT_DESKTOP`, `XDG_SESSION_TYPE` — and execs whatever compositor you name. wlroots compositors (sway, labwc, mango) and dwl read that contract directly, so they need no generated config; niri is the special case and gets its cursor/keyboard materialized into the generated `session.kdl`. Hyprland is not adapted (it ignores the env contract) — bring your own Hyprland config if you use it.

To reuse this session elsewhere, start the compositor-agnostic autostart from your compositor's startup hook:

```sh
# sway (~/.config/sway/config):
exec ~/.local/bin/autostart

# labwc (~/.config/labwc/autostart, executable):
~/.local/bin/autostart
```

(Niri already does this via `spawn-at-startup "autostart"` in `config.kdl`.)

Night light (`NIGHT_LIGHT` in `session.env`): `auto` follows sunrise/sunset from coordinates in `session.local.env`, falling back to your system timezone via `zone.tab` (skipped with a log line when neither resolves); `schedule` uses fixed local `NIGHT_LIGHT_START`/`END` times; `on` is always warm; `off` disables it everywhere. Coordinates are never hardcoded.

Support tiers:

| Tier | Systems | Expectation |
|---|---|---|
| 1 | Linux + systemd + glibc (Arch/CachyOS tested, Fedora expected) | Full setup |
| 2 | Linux non-systemd / musl (Void) | Nearly full; manual PipeWire path when `AUDIO=true` |
| 3 | FreeBSD | Best effort with sway + foot + fuzzel + waybar; niri/Hyprland configs inert, a few helpers are Linux-only (noted in their headers) |

Core packages by distro (names as of writing; `--doctor` prints the exact command for your distro; `util-linux` provides the optional `flock`/`setsid`):

| Command | Arch / CachyOS | Fedora | Void | FreeBSD |
|---|---|---|---|---|
| compositor | `niri` or `sway` | `niri` or `sway` | `niri` or `sway` | `sway` |
| `foot` | `foot` | `foot` | `foot` | `foot` |
| `fuzzel` | `fuzzel` | `fuzzel` | `fuzzel` | `fuzzel` |
| `fnott` | `fnott` | `fnott` | `fnott` | `fnott` |
| `wl-paste` | `wl-clipboard` | `wl-clipboard` | `wl-clipboard` | `wl-clipboard` |
| `dbus-update-activation-environment` | `dbus` | `dbus-tools` | `dbus` | `dbus` |
| `flock`, `setsid` | `util-linux` | `util-linux` | `util-linux` | (base) |
| `git` | `git` | `git` | `git` | `git` |

## Changing the Porcelain palette

`.config/porcelain/palette.css` is canonical only for CSS consumers (GTK3/4 via `colors.css` imports, Waybar — those update live, libadwaita included). To change just the accent, run `porcelain-accent <new-hex>`: it replaces the current accent value in `palette.css` and every hardcoded copy below (including installed Firefox profile copies and hyprlock's decimal form), then reload/restart the non-CSS consumers. It edits the deployed config — with copy-mode installs, point `XDG_CONFIG_HOME` at this repo's `.config` (or use `--link`) so the change persists here. For a full palette redesign, edit `palette.css` and update the same values in:

- `.config/foot/colors.ini`, `.config/fuzzel/colors.ini`, `.config/fnott/fnott.ini`
- `.config/tmux/tmux.conf`, `.config/imv/config`, `.config/hypr/hyprlock.conf`
- `.config/niri/layout.kdl`
- `.config/qt5ct/colors/porcelain.conf`, `.config/qt6ct/colors/porcelain.conf`
- `.config/nvim/lua/speyll/palette.lua` (consumed by the colorscheme and hardline plugins; hardline's cterm numbers for non-accent roles live in `nvim-hardline.lua`)
- `.config/mozilla/firefox/chrome/userChrome.css` (the `--porcelain-*` block in `:root`; note `--porcelain-hover` is a derived value not in `palette.css`)
- `.local/bin/fuzz-launcher` (wvkbd colors)

Use whatever you find useful.
