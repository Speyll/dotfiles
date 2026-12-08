# Porcelain — Balanced Dark

Static colour configuration shared by GTK3, GTK4/Libadwaita, Qt5/Qt6 and the
desktop utilities. There is no generator, theme manager or runtime colour
daemon; every file is maintained by hand from the palette below.

## Palette

### Neutral

| Role | Hex | GTK name |
|---|---|---|
| Background | `#222329` | `@porcelain_bg` |
| Surface | `#2b2c33` | `@porcelain_surface` |
| Elevated surface | `#393a45` | `@porcelain_elevated` |
| Muted foreground | `#7d7f8b` | `@porcelain_muted` |
| Secondary foreground | `#aeb0bd` | `@porcelain_secondary` |
| Foreground | `#e8e8ee` | `@porcelain_fg` |
| Bright foreground | `#f1f1f5` | `@porcelain_bright` |
| Brightest foreground | `#fafafd` | `@porcelain_brightest` |

### Accents

| Role | Hex | GTK name |
|---|---|---|
| Rose | `#e39aaa` | `@porcelain_rose` |
| Peach | `#dda58f` | `@porcelain_peach` |
| Butter | `#e3c77f` | `@porcelain_butter` |
| Sage | `#9ac8a8` | `@porcelain_sage` |
| Dusty cyan | `#88c9ce` | `@porcelain_cyan` |
| Powder blue | `#9abce3` | `@porcelain_blue` |
| Lavender | `#bba8e3` | `@porcelain_lavender` |
| Pink | `#cd9fbd` | `@porcelain_pink` |

Dusty cyan is the primary accent for selection, focus and interactive emphasis.
Lavender is the secondary accent (syntax and decorative uses).
Ordinary buttons and surfaces stay neutral.

## Consumers

- `palette.css` — canonical `@define-color` definitions. GTK3-safe.
- `~/.config/gtk-3.0/colors.css` — imports the palette and maps GTK3 named colours.
- `~/.config/gtk-4.0/colors.css` — imports the palette and maps GTK4 named colours.
- `~/.config/gtk-4.0/gtk.css` — maps the palette to Libadwaita's element-scoped
  CSS variables (`window { --window-bg-color: …; }`). Libadwaita 1.10 ignores
  ordinary `@define-color`/`:root` overrides for its own palette, so this is the
  supported override point.
- `~/.config/waybar/colors.css` — imports the palette and exposes the Base16
  names used by the existing Waybar stylesheet.
- `~/.config/qt5ct/colors/porcelain.conf` (20-colour list) and
  `~/.config/qt6ct/colors/porcelain.conf` (same palette plus PlaceholderText,
  21 entries) — static Qt palettes derived from the same values, loaded by the
  regular qt5ct/qt6ct platform themes via `~/`-relative `color_scheme_path`.
- `qt-fusion.qss` (this directory) — shared Fusion refinement loaded by both
  qt5ct and qt6ct via their `stylesheets` setting. Complete-subcontrol rules
  only; native buttons, indicators, sliders and combo/spin arrows untouched.
- Qt5ct/Qt6ct `icon_theme` selects the Qt icon theme (currently the installed
  Papirus-Dark, used for testing; the final choice is separate). GTK keeps the
  Adwaita icon theme. Fusion remains the widget style.
- Foot, Fuzzel, fnott, Mako, Neovim, nvim-hardline, swayimg, niri, tmux and
  wvkbd use the same values in their native configuration formats.

## Toolkit limitations

- GTK3 has no CSS variables; only `@define-color` is used.
- Libadwaita does not accept arbitrary hex accents through
  `org.gnome.desktop.interface accent-color`; that setting only accepts named
  accents. `teal` is used as the closest API fallback, while exact dusty cyan is
  applied through the element-scoped variables above.
- GTK2 has no Adwaita theme installed on this system. It falls back to the
  built-in Raleigh theme, with Adwaita icons and the same cursor/font settings.
- Qt5 and Qt6 use Fusion (`style=Fusion` in qt5ct.conf/qt6ct.conf).
  qt5ct and qt6ct are static palette loaders only; they are not used as
  interactive theme managers. No `QT_STYLE_OVERRIDE` is exported: it made
  qt6ct's own GUI warn about misconfiguration, and the configs already
  select Fusion (reported as the Fusion-based `qt<ver>ct-style` wrapper,
  visually plain Fusion with no QSS loaded).
- Qt6 uses regular qt6ct (no KDE patch, no KColorScheme): its native `.conf`
  palette format is used, with the 21-entry list its loader requires. The old
  KDE-format `porcelain.colors` and `~/.config/kdeglobals` are gone from the
  host setup. Flatpak Dolphin is unaffected — it uses the KDE Platform runtime
  and its own sandbox config, independent of host qt6ct.
- The system Adwaita icon theme (`adwaita-icon-theme`) has `Hidden=true` in its
  `index.theme`, so KDE/Qt pickers intentionally do not offer it. There is no
  user-level copy or symlink override for it; Qt icon selection is left to
  qt5ct/qt6ct with a complete installed theme.
