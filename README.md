# dotfiles

[![showcase](https://raw.githubusercontent.com/Speyll/moire/refs/heads/main/backup/still/rice/thumbnail.avif)](https://raw.githubusercontent.com/Speyll/moire/refs/heads/main/backup/animated/rice/animated_wall.mp4)

My personal Linux setup running **Niri** on Wayland.

I like keeping things minimal. Small applications, simple configs, a few scripts to glue everything together. No desktop environment, no unnecessary services, no dotfiles manager or installer. Just the things I actually use.

Most of the setup follows **Porcelain**, It gives the desktop a consistent look without making every application feel the same. Everything fits together, but each app keeps its native feel, no extra theme gtk use their default adwaita and qt apps use fusion.

## Setup

| | |
|---|---|
| Compositor | Niri |
| Terminal | Foot |
| Shell | Bash |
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

## Porcelain


![grim](https://raw.githubusercontent.com/Speyll/moire/refs/heads/main/backup/still/rice/grim.avif)

**Porcelain, Balanced Dark**

A dark charcoal palette with soft neutral tones and muted accents. Dusty cyan is the main accent, with a few warmer colours used where they make sense.

I use it across the desktop so the terminal, editor, launcher, notifications and GUI applications feel like parts of the same setup. Nothing too colourful or distracting.

## Usage

No installer or dotfiles manager. The repository mirrors `$HOME`, so I copy files to their corresponding locations manually.

To launch niri (or any wayland standalone compositor really) I do `start-comp niri-session` you should check the start-comp script in ~/.local/bin if interessed.

Check the machine-specific paths before copying, especially monitor names, the headphone EQ profile path, and autostart settings.

Use whatever you find useful.
