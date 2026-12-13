#!/bin/sh
# install.sh — deploy this dotfiles repo into $HOME.
#
# The repo mirrors $HOME, so deployment is auto-discovery: every file is
# copied to the same relative path under $HOME, except a short exception
# list (root non-deployables, runtime state files, @HOME@-templated files,
# the Firefox profile location, and session.kdl generation). There is no
# per-file manifest to drift out of sync with the tree.
#
# Usage:
#   ./install.sh            copy files into $HOME (default)
#   ./install.sh --link     symlink instead of copying (templated files and
#                           Firefox chrome are always copied)
#   ./install.sh --dry-run  print what would happen, change nothing
#   ./install.sh --check    report missing/differing files, change nothing
#   ./install.sh --doctor   check OS and external dependencies, change nothing
#   ./install.sh --deps     offer to install missing required packages (sudo), then exit
#   ./install.sh --extras   also install the Speyll fonts/cursors (git clone)
#   ./install.sh --firefox  also enable Firefox's legacy stylesheet pref

set -eu

SRC_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DEST_HOME=$HOME
MODE=copy
DRY_RUN=0
CHECK=0
DOCTOR=0
DEPS=0
EXTRAS=0
FIREFOX_PREF=0

usage() {
    awk 'NR < 2 { next } /^set -eu$/ { exit } { sub(/^# ?/, ""); print }' "$0"
}

while [ $# -gt 0 ]; do
    case $1 in
        --link)     MODE=link ;;
        --dry-run)  DRY_RUN=1 ;;
        --check)    CHECK=1 ;;
        --doctor)   DOCTOR=1 ;;
        --deps)     DEPS=1 ;;
        --extras)   EXTRAS=1 ;;
        --firefox)  FIREFOX_PREF=1 ;;
        --help|-h)  usage; exit 0 ;;
        *) echo "install.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

case $DEST_HOME in
    ''|/)
        echo "install.sh: refusing to run with an empty or root HOME" >&2
        exit 1
        ;;
esac

# Normalize trailing slashes so the same-directory guard below cannot be
# bypassed with e.g. HOME=/path/to/repo/.
while [ "$DEST_HOME" != / ]; do
    case $DEST_HOME in
        */) DEST_HOME=${DEST_HOME%/} ;;
        *)  break ;;
    esac
done

same_dir() { # physical path comparison (follows symlinks, trailing slashes)
    [ -d "$1" ] && [ -d "$2" ] &&
        [ "$(CDPATH= cd -- "$1" 2>/dev/null && pwd -P)" = "$(CDPATH= cd -- "$2" 2>/dev/null && pwd -P)" ]
}

if [ "$DEST_HOME" = "$SRC_DIR" ] || same_dir "$DEST_HOME" "$SRC_DIR"; then
    echo "install.sh: refusing to install the repo onto itself ($SRC_DIR)" >&2
    exit 1
fi

if [ "$CHECK" = 1 ] && [ "$DRY_RUN" = 1 ]; then
    echo "install.sh: warning: --dry-run ignored with --check (check never changes anything)" >&2
    DRY_RUN=0
fi

# --- Exception lists --------------------------------------------------------

is_root_excluded() {
    case $1 in
        README.md|install.sh|.gitignore|LICENSE|Makefile) return 0 ;;
        *) return 1 ;;
    esac
}

is_state_file() {
    # Runtime state plus machine-local files: never deployed from the repo
    # copy and never overwritten in $HOME (they are per-machine by design).
    case $1 in
        .config/pcmanfm-qt/default/recent-files.conf|.config/gtk-2.0/gtkfilechooser.ini|.config/session.local.env|.config/niri/outputs.local.kdl) return 0 ;;
        *) return 1 ;;
    esac
}

is_junk_file() {
    case $1 in
        *.swp|*.swo|*.bak|*~|.DS_Store|*/.DS_Store) return 0 ;;
        *) return 1 ;;
    esac
}

is_template_file() {
    case $1 in
        .config/qt5ct/qt5ct.conf|.config/qt6ct/qt6ct.conf|.config/pipewire/pipewire.conf.d/20-ath-m40x-eq.conf) return 0 ;;
        *) return 1 ;;
    esac
}

is_chmod_file() {
    case $1 in
        # Sourced libraries are deliberately not executable (644 in git);
        # chmodding/checking them would only create mode drift.
        .config/hypr/scripts/*-lib.sh) return 1 ;;
        .local/bin/*|.config/hypr/scripts/*.sh) return 0 ;;
        *) return 1 ;;
    esac
}

# --- Helpers ----------------------------------------------------------------

info() { printf '%s\n' "$*"; }
warn() { printf 'install.sh: warning: %s\n' "$*" >&2; }

# Escape &, | and \ for use as a sed replacement string.
esc_home=$(printf '%s' "$DEST_HOME" | sed 's/[&|\\]/\\&/g')

render_template() { # src dst ($@HOME@ -> $DEST_HOME)
    sed "s|@HOME@|$esc_home|g" "$SRC_DIR/$1" > "$2"
}

deploy_one() { # rel
    rel=$1
    src=$SRC_DIR/$rel
    dst=$DEST_HOME/$rel

    if [ "$DRY_RUN" = 1 ]; then
        if is_template_file "$rel"; then
            info "would template $rel -> $dst (@HOME@ -> $DEST_HOME)"
        elif [ "$MODE" = link ]; then
            info "would link $rel -> $dst"
        else
            info "would copy $rel -> $dst"
        fi
        return 0
    fi

    mkdir -p "$(dirname -- "$dst")"

    if is_template_file "$rel"; then
        # Templated files are always copied (a symlink would keep @HOME@).
        # Remove any existing symlink first: cp onto a symlink would write
        # through it and corrupt the repo source file.
        [ -L "$dst" ] && rm -f "$dst"
        tmp=$(mktemp "${TMPDIR:-/tmp}/dotfiles.XXXXXX")
        render_template "$rel" "$tmp"
        chmod 644 "$tmp"
        cp "$tmp" "$dst"
        rm -f "$tmp"
    elif [ "$MODE" = link ]; then
        ln -sf "$src" "$dst"
    else
        # Copying onto a symlink (from a previous --link install) would
        # dereference and fail/write through to the source; replace it.
        [ -L "$dst" ] && rm -f "$dst"
        cp "$src" "$dst"
    fi

    if is_chmod_file "$rel"; then
        # In --link mode $dst is a symlink into the repo: chmod would follow
        # it and mutate the repo file's mode. Repo modes are already correct.
        [ -L "$dst" ] || chmod +x "$dst"
    fi
}

deploy_firefox() {
    src=$SRC_DIR/.config/mozilla/firefox/chrome/userChrome.css
    [ -f "$src" ] || return 0

    found=0
    for profile in "$DEST_HOME/.config/mozilla/firefox"/*.default* \
                   "$DEST_HOME/.mozilla/firefox"/*.default*; do
        [ -d "$profile" ] || continue
        found=1
        dst=$profile/chrome/userChrome.css
        if [ "$DRY_RUN" = 1 ]; then
            info "would copy $src -> $dst (Firefox profile)"
            [ "$FIREFOX_PREF" = 1 ] && info "would ensure legacy stylesheet pref in $profile/user.js"
        else
            mkdir -p "$(dirname -- "$dst")"
            cp "$src" "$dst"
            info "firefox: installed userChrome.css into ${profile##*/}"
            if [ "$FIREFOX_PREF" = 1 ]; then
                pref=$profile/user.js
                if grep -q 'toolkit.legacyUserProfileCustomizations.stylesheets' "$pref" 2>/dev/null; then
                    info "firefox: legacy stylesheet pref already present in ${profile##*/}/user.js"
                else
                    printf 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);\n' >> "$pref"
                    info "firefox: enabled legacy stylesheet pref in ${profile##*/}/user.js"
                fi
            fi
        fi
    done

    if [ "$found" = 0 ]; then
        if [ "$DRY_RUN" = 1 ]; then
            info "no Firefox profile found (dry-run: nothing to copy)"
        else
            warn "no Firefox profile found under ~/.config/mozilla/firefox or ~/.mozilla/firefox;"
            warn "copy chrome/userChrome.css into a profile's chrome/ directory yourself and"
            warn "enable toolkit.legacyUserProfileCustomizations.stylesheets in about:config."
        fi
    fi
}

sync_session_fragment() {
    settings=$DEST_HOME/.local/bin/speshell-settings
    if [ "$DRY_RUN" = 1 ]; then
        info "would run: speshell-settings --sync (regenerate niri/session.kdl)"
        return 0
    fi
    if [ -x "$settings" ]; then
        # NOTE: do not pre-remove the deployed fragment. The generator
        # writes a temp file and mv-replaces it atomically (in --link mode
        # that replaces the symlink itself). If validation fails, the old
        # fragment must survive untouched — removing it first would leave
        # niri with no user config at all.
        if ! HOME=$DEST_HOME XDG_CONFIG_HOME=$DEST_HOME/.config \
                "$settings" --sync >/dev/null 2>&1; then
            warn "session.kdl regeneration failed; previous fragment kept (non-fatal)"
        fi
    fi
}

# --- Doctor -----------------------------------------------------------------

# Sets globals: missing_required, missing_optional, compositor.
# Required = the session scripts invoke these unguarded. Optional =
# every use site is feature-guarded (command -v / [ -n ... ]) so the
# session still starts without them, just without that feature.
compute_missing() {
    missing_required=""
    # Any one compositor satisfies the requirement (niri is not mandatory).
    compositor=""
    for cmd in niri sway Hyprland; do
        if command -v "$cmd" >/dev/null 2>&1; then compositor=$cmd; break; fi
    done
    [ -n "$compositor" ] || missing_required="$missing_required compositor(niri|sway|Hyprland)"
    for cmd in foot fuzzel fnott wl-paste dbus-update-activation-environment git; do
        command -v "$cmd" >/dev/null 2>&1 || missing_required="$missing_required $cmd"
    done
    # flock and busctl are optional: every use site is guarded (wallpaper
    # serialization warns and continues; busctl use is behind has_systemd).
    missing_optional=""
    for cmd in waybar wlsunset cliphist gnome-keyring-daemon ddcutil \
               brightnessctl playerctl wpctl curl setsid whiptail nmtui \
               bluetui swaybg mpvpaper openrgb tmux nvim hyprlock \
               footclient fc-cache flock busctl; do
        command -v "$cmd" >/dev/null 2>&1 || missing_optional="$missing_optional $cmd"
    done
}

distro_family() {
    if [ "$(uname -s)" = "FreeBSD" ]; then
        echo freebsd
        return
    fi
    _df_id=$(sed -n 's/^ID=//p' /etc/os-release 2>/dev/null | head -n 1 | tr -d '"')
    case $_df_id in
        arch|cachyos|endeavouros|manjaro) echo arch; return ;;
        fedora) echo fedora; return ;;
        void) echo void; return ;;
    esac
    # Derivatives (Manjaro & friends): fall back to ID_LIKE.
    _df_like=$(sed -n 's/^ID_LIKE=//p' /etc/os-release 2>/dev/null | head -n 1 | tr -d '"')
    case $_df_like in
        *arch*) echo arch ;;
        *fedora*) echo fedora ;;
        *) echo unknown ;;
    esac
}

# Sets globals DEPS_PKGS and DEPS_CMD (empty command for unknown families)
# from the current $missing_required.
deps_command() {
    _family=$(distro_family)
    DEPS_PKGS=""
    for cmd in $missing_required; do
        case $cmd in
            compositor*)
                if [ "$_family" = freebsd ]; then _pkg=sway; else _pkg=niri; fi
                ;;
            wl-paste) _pkg=wl-clipboard ;;
            dbus-update-activation-environment)
                if [ "$_family" = fedora ]; then _pkg=dbus-tools; else _pkg=dbus; fi
                ;;
            *) _pkg=$cmd ;;
        esac
        DEPS_PKGS="$DEPS_PKGS $_pkg"
    done
    case $_family in
        arch)    DEPS_CMD="sudo pacman -S --needed$DEPS_PKGS" ;;
        fedora)  DEPS_CMD="sudo dnf install$DEPS_PKGS" ;;
        void)    DEPS_CMD="sudo xbps-install$DEPS_PKGS" ;;
        freebsd) DEPS_CMD="sudo pkg install$DEPS_PKGS" ;;
        *)       DEPS_CMD="" ;;
    esac
}

doctor() {
    info "== install.sh --doctor =="
    info "OS: $(uname -s) $(uname -r)"
    if [ -f /etc/os-release ]; then
        info "distro: $(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | head -n 1 | tr -d '\"')"
    fi
    info "installing into: $DEST_HOME"

    compute_missing
    if [ -n "$compositor" ]; then
        info "compositor: $compositor found"
    fi
    if [ -n "$missing_required" ]; then
        info "missing REQUIRED dependencies:$missing_required"
    else
        info "required dependencies: all found"
    fi
    if [ -n "$missing_optional" ]; then
        info "missing optional dependencies:$missing_optional"
    else
        info "optional dependencies: all found"
    fi
    if [ -n "$missing_required$missing_optional" ]; then
        info "install hints: arch/cachyos=pacman, fedora=dnf, void=xbps-install, freebsd=pkg"
    fi

    info ""
    info "machine-specific values to audit before copying (README.md):"
    info "  .config/niri/outputs.kdl            monitor names, rotation, scale"
    info "  .config/niri/config.kdl             tablet/touch map-to-output"
    info "  .config/session.env                 WALLPAPER_DIR, keyboard, night-light mode/temp"
    info "                                      (coordinates: session.local.env or system timezone)"
    info "  .config/pipewire/pipewire.conf.d/   headphone EQ profile (ATH-M40x)"
    info "  templated by this installer: qt5ct/qt6ct conf, 20-ath-m40x-eq.conf (@HOME@)"

    if [ -n "$missing_required" ]; then
        deps_command
        if [ -n "$DEPS_CMD" ]; then
            info "install missing required packages with: $DEPS_CMD"
            info "(or re-run with --deps to confirm here)"
        else
            info "unknown distro family; needed packages:$DEPS_PKGS"
        fi
    fi

    # .desktop files referenced by mimeapps.list that are neither shipped
    # in this repo nor installed system-wide (e.g. torrent.desktop).
    if [ -f "$SRC_DIR/.config/mimeapps.list" ]; then
        for desktop in $(grep -oE '[A-Za-z0-9._-]+\.desktop' "$SRC_DIR/.config/mimeapps.list" | sort -u); do
            [ -f "$SRC_DIR/.local/share/applications/$desktop" ] && continue
            [ -f "$DEST_HOME/.local/share/applications/$desktop" ] && continue
            [ -f "/usr/share/applications/$desktop" ] && continue
            info "mimeapps: $desktop is not shipped in this repo and not found in /usr/share/applications (install its package or drop the association)"
        done
    fi

    # Resolve WALLPAPER_DIR from the deployed session.env (it may use
    # $HOME / ${XDG_PICTURES_DIR:-...} forms) instead of assuming a default.
    _wall_dir=$DEST_HOME/Pictures/walls
    if [ -f "$DEST_HOME/.config/session.env" ]; then
        _wall_raw=$(sed -n 's/^WALLPAPER_DIR="\(.*\)"$/\1/p' "$DEST_HOME/.config/session.env" | head -n 1)
        case $_wall_raw in
            '${XDG_PICTURES_DIR:-$HOME/Pictures}'/*)
                _wall_dir="${XDG_PICTURES_DIR:-$DEST_HOME/Pictures}/${_wall_raw##*/}" ;;
            '$HOME'/*) _wall_dir=$DEST_HOME/${_wall_raw#\$HOME/} ;;
            /*) _wall_dir=$_wall_raw ;;
            '') ;;
            *) _wall_dir=$DEST_HOME/$_wall_raw ;;
        esac
    fi
    if [ ! -d "$_wall_dir" ]; then
        info "wallpaper: $_wall_dir does not exist yet (online feeds still work; local modes need this directory)"
    fi

    cursor_name=$(sed -n 's/^CURSOR="\(.*\)"$/\1/p' "$DEST_HOME/.config/session.env" 2>/dev/null | head -n 1)
    if [ -n "$cursor_name" ] && [ ! -d "$DEST_HOME/.local/share/icons/$cursor_name" ]; then
        info "cursor theme $cursor_name not found in $DEST_HOME/.local/share/icons (run install.sh --extras)"
    fi

    [ -z "$missing_required" ]
}

install_deps() {
    # Relies on compute_missing globals (doctor() ran first in main).
    [ -n "${missing_required+x}" ] || compute_missing
    if [ -z "$missing_required" ]; then
        info "install.sh: all required dependencies already present"
        return 0
    fi
    deps_command
    if [ -z "$DEPS_CMD" ]; then
        warn "unknown distro family; install these packages manually:$DEPS_PKGS"
        return 0
    fi
    info "missing required:$missing_required"
    info "would run: $DEPS_CMD"
    if [ "$DRY_RUN" = 1 ]; then
        return 0
    fi
    if [ ! -t 0 ]; then
        warn "--deps needs an interactive terminal; run manually: $DEPS_CMD"
        return 0
    fi
    command -v sudo >/dev/null 2>&1 || {
        warn "sudo not found; run manually: $DEPS_CMD"
        return 0
    }
    printf 'Run this now with sudo? [y/N] '
    read -r _ans || _ans=""
    case $_ans in
        y|Y|yes|YES) $DEPS_CMD ;; # word-splitting intentional: flat pkg list
        *) info "skipped (run manually: $DEPS_CMD)" ;;
    esac
}

# Clone (depth 1) or update a Speyll extras repo and merge-copy its files
# into the destination share dir. The temp clone lives inside the
# destination and is removed afterwards; the copy skips .git by name.
install_extras_repo() { # $1=url $2=temp-name $3=dest-dir $4=label
    _url=$1; _tmp=$3/$2; _dest=$3; _label=$4
    if [ "$DRY_RUN" = 1 ]; then
        info "would install $_label from $_url into $_dest"
        return 0
    fi
    mkdir -p "$_dest" || { warn "extras: cannot create $_dest"; return 1; }
    if [ -d "$_tmp/.git" ] && (cd "$_tmp" && GIT_TERMINAL_PROMPT=0 git pull --ff-only >/dev/null 2>&1); then
        : # updated in place
    else
        rm -rf "$_tmp"
        GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$_url" "$_tmp" >/dev/null 2>&1 ||
            { warn "extras: clone failed for $_label ($_url)"; return 1; }
    fi
    set -- "$_tmp"/*
    if [ ! -e "$1" ]; then
        warn "extras: $_label clone produced no files"
        rm -rf "$_tmp"
        return 1
    fi
    # Merge-copy per entry (not mv): family/theme subdirs already in DEST
    # must update in place; mv refuses to overwrite non-empty directories.
    for _entry in "$_tmp"/* "$_tmp"/.[!.]* "$_tmp"/..?*; do
        [ -e "$_entry" ] || continue
        case ${_entry##*/} in
            .git) continue ;;
        esac
        cp -R "$_entry" "$_dest"/ || {
            warn "extras: failed to install $_label files"
            rm -rf "$_tmp"
            return 1
        }
    done
    rm -rf "$_tmp"
    if [ "$_label" = fonts ] && command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f >/dev/null 2>&1 ||
            warn "extras: fc-cache failed (fonts are installed; run fc-cache manually)"
    fi
    info "extras: $_label installed"
}

run_extras() {
    install_extras_repo "https://github.com/Speyll/fonts.git" fonts_repo \
        "$DEST_HOME/.local/share/fonts" fonts ||
        warn "extras: fonts installation failed (non-fatal)"
    install_extras_repo "https://github.com/Speyll/cursors.git" cursors_repo \
        "$DEST_HOME/.local/share/icons" cursors ||
        warn "extras: cursors installation failed (non-fatal)"

    # Verify the session cursor theme and at least one font actually landed.
    # Skipped under --dry-run: nothing was installed, so warnings would lie.
    if [ "$DRY_RUN" != 1 ]; then
        cursor_name=$(sed -n 's/^CURSOR="\(.*\)"$/\1/p' "$DEST_HOME/.config/session.env" 2>/dev/null | head -n 1)
        if [ -n "$cursor_name" ] && [ ! -d "$DEST_HOME/.local/share/icons/$cursor_name" ]; then
            warn "extras: cursor theme $cursor_name not found under ~/.local/share/icons after install (check the Speyll/cursors layout)"
        fi
        if ! find "$DEST_HOME/.local/share/fonts" -maxdepth 2 \( -name '*.ttf' -o -name '*.otf' \) 2>/dev/null | grep -q .; then
            warn "extras: no font files found under ~/.local/share/fonts after install"
        fi
    fi
}

# --- Check ------------------------------------------------------------------

check_one() { # rel -> 0 ok, 1 differs
    rel=$1
    dst=$DEST_HOME/$rel
    if [ ! -f "$dst" ]; then
        info "MISSING  $rel"
        return 1
    fi
    # session.kdl is generated from the deployed session.env (+ local
    # overrides), not copied verbatim; coherence is checked separately by
    # check_fragment. Exempt in both copy and link modes.
    if [ "$rel" = ".config/niri/session.kdl" ]; then
        return 0
    fi
    # style.css is the UI-selected position copy (Bar > Position writes it);
    # coherence with the deployed bar config's position is checked by
    # check_style_coherence instead of a byte compare against the repo copy.
    if [ "$rel" = ".config/waybar/style.css" ]; then
        return 0
    fi
    if is_template_file "$rel"; then
        tmp=$(mktemp "${TMPDIR:-/tmp}/dotfiles.XXXXXX")
        render_template "$rel" "$tmp"
        if cmp -s "$tmp" "$dst"; then
            rm -f "$tmp"
            return 0
        fi
        rm -f "$tmp"
        info "DIFFERS  $rel (templated)"
        return 1
    fi
    if [ "$MODE" = link ]; then
        # session.kdl is deliberately a regular generated file even in link
        # mode (the generator replaces the symlink); coherence with
        # session.env is verified separately by check_fragment.
        if [ "$rel" = ".config/niri/session.kdl" ]; then
            [ -f "$dst" ] && return 0
            info "MISSING  $rel"
            return 1
        fi
        if [ ! -L "$dst" ]; then
            info "DIFFERS  $rel (expected symlink in --link mode)"
            return 1
        fi
        [ "$(readlink "$dst")" = "$SRC_DIR/$rel" ] && return 0
        info "DIFFERS  $rel (symlink target)"
        return 1
    fi
    cmp -s "$SRC_DIR/$rel" "$dst" || { info "DIFFERS  $rel"; return 1; }
    if is_chmod_file "$rel" && [ ! -x "$dst" ]; then
        info "NOT-EXEC $rel"
        return 1
    fi
    return 0
}

# --- Check extras (Firefox profile + generated fragment coherence) ----------

check_firefox() {
    src=$SRC_DIR/.config/mozilla/firefox/chrome/userChrome.css
    [ -f "$src" ] || return 0
    for profile in "$DEST_HOME/.config/mozilla/firefox"/*.default* \
                   "$DEST_HOME/.mozilla/firefox"/*.default*; do
        [ -d "$profile" ] || continue
        dst=$profile/chrome/userChrome.css
        if [ ! -f "$dst" ]; then
            info "MISSING  firefox chrome/userChrome.css in ${profile##*/}"
            failures=$((failures + 1))
        elif ! cmp -s "$src" "$dst"; then
            info "DIFFERS  firefox chrome/userChrome.css in ${profile##*/}"
            failures=$((failures + 1))
        fi
    done
}

check_fragment() {
    # Regenerate the fragment into a scratch config home from the deployed
    # session.env and compare with the deployed session.kdl. Runs the
    # deployed speshell-settings --sync, which never writes to DEST_HOME here
    # because XDG_CONFIG_HOME points at the scratch tree.
    settings=$DEST_HOME/.local/bin/speshell-settings
    deployed=$DEST_HOME/.config/niri/session.kdl
    [ -x "$settings" ] && [ -f "$deployed" ] || return 0
    [ -f "$DEST_HOME/.config/session.env" ] || return 0
    if [ -z "$(grep -E '^[[:space:]]*include[[:space:]]+"session\.kdl"' \
            "$DEST_HOME/.config/niri/config.kdl" 2>/dev/null)" ]; then
        return 0
    fi

    scratch=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-check.XXXXXX")
    mkdir -p "$scratch/.config/niri"
    cp "$DEST_HOME/.config/session.env" "$scratch/.config/session.env"
    # Local overrides affect the generated fragment; mirror them too or the
    # scratch generation disagrees with the deployed fragment (false positive).
    [ -f "$DEST_HOME/.config/session.local.env" ] &&
        cp "$DEST_HOME/.config/session.local.env" "$scratch/.config/session.local.env"
    printf 'include "session.kdl"\n' > "$scratch/.config/niri/config.kdl"
    # NIRI_SOCKET must not leak in: --check changes nothing, and a live
    # socket would make the scratch sync reload the running compositor.
    if HOME=$scratch XDG_CONFIG_HOME=$scratch/.config NIRI_SOCKET= \
            "$settings" --sync >/dev/null 2>&1; then
        if ! cmp -s "$scratch/.config/niri/session.kdl" "$deployed"; then
            info "DIFFERS  .config/niri/session.kdl (stale vs session.env; login regenerates it)"
            failures=$((failures + 1))
        fi
    else
        info "SKIP     session.kdl coherence check (generator failed in scratch tree)"
    fi
    rm -rf "$scratch"
}

check_style_coherence() {
    deployed_style=$DEST_HOME/.config/waybar/style.css
    [ -f "$deployed_style" ] || return 0 # MISSING already reported by check_one
    [ -f "$DEST_HOME/.config/session.env" ] || return 0
    style_name=$(sed -n 's/^WAYBAR_STYLE="\(.*\)"$/\1/p' "$DEST_HOME/.config/session.env" | head -n 1)
    [ -n "$style_name" ] && [ "$style_name" != none ] || return 0
    cfg=$DEST_HOME/.config/waybar/$style_name-config
    [ -f "$cfg" ] || return 0
    pos=$(awk '
        function scan(line,   i, c) {
            for (i = 1; i <= length(line); i++) {
                c = substr(line, i, 1)
                if (inblock) { if (c == "*" && substr(line, i + 1, 1) == "/") { inblock = 0; i++ } continue }
                if (instr) { if (c == "\\") i++; else if (c == "\"") instr = 0; continue }
                if (c == "\"") { instr = 1; continue }
                if (c == "/" && substr(line, i + 1, 1) == "*") { inblock = 1; i++; continue }
                if (c == "/") break
                if (c == "{") depth++
                else if (c == "}") depth--
            }
        }
        {
            t = $0; sub(/^[[:space:]]+/, "", t)
            db = depth; was = inblock; scan($0)
            if (db == 1 && !was && t ~ /^"position"[[:space:]]*:/) {
                n = split(t, parts, "\"")
                for (i = 1; i <= n; i++) if (parts[i] == "position") { print parts[i + 2]; exit }
            }
        }' "$cfg" 2>/dev/null)
    [ -n "$pos" ] || return 0
    want=$DEST_HOME/.config/waybar/style-$pos.css
    [ -f "$want" ] || { info "SKIP style.css coherence (no stylesheet for position $pos)"; return 0; }
    cmp -s "$deployed_style" "$want" || {
        info "DIFFERS  .config/waybar/style.css (not the $pos stylesheet for $style_name)"
        failures=$((failures + 1))
    }
}

# --- Main -------------------------------------------------------------------

if [ "$DOCTOR" = 1 ] && [ "$DEPS" = 1 ]; then
    warn "--doctor with --deps: doctor report first, then the deps offer"
    doctor || true
    install_deps
    exit 0
fi

if [ "$DOCTOR" = 1 ]; then
    doctor
    exit $?
fi

if [ "$DEPS" = 1 ]; then
    # --deps is standalone: report + offer, then exit without deploying.
    doctor || true
    install_deps
    exit 0
fi

list=$(mktemp "${TMPDIR:-/tmp}/dotfiles.XXXXXX")
trap 'rm -f "$list"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

(
    cd "$SRC_DIR"
    find . -path ./.git -prune -o -type f -print
) | sed 's|^\./||' | sort > "$list"

failures=0
deployed=0
skipped=0
while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if is_root_excluded "$rel" || is_state_file "$rel" || is_junk_file "$rel"; then
        skipped=$((skipped + 1))
        continue
    fi
    if [ "$CHECK" = 1 ]; then
        check_one "$rel" || failures=$((failures + 1))
    else
        deploy_one "$rel"
        deployed=$((deployed + 1))
    fi
done < "$list"

if [ "$CHECK" = 1 ]; then
    check_firefox
    check_fragment
    check_style_coherence
    if [ "$failures" = 0 ]; then
        info "check: $DEST_HOME is in sync with $SRC_DIR ($skipped excluded files not checked)"
        exit 0
    fi
    info "check: $failures file(s) missing or differing (see above)"
    exit 1
fi

deploy_firefox
sync_session_fragment

if [ "$EXTRAS" = 1 ]; then
    run_extras
fi

if [ "$DRY_RUN" = 1 ]; then
    info "dry-run: $deployed file(s) would be deployed, $skipped excluded; nothing changed"
else
    info "done: $deployed file(s) deployed into $DEST_HOME ($skipped excluded)"
fi
