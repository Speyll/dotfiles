#!/bin/sh
# install.sh — deploy this dotfiles repo into $HOME.
#
# Auto-discovery: every file in the repo is copied to the same relative path
# under $HOME, except root files, runtime state, and @HOME@ templates.
# Pass PATH arguments to filter (substring match on repo-relative path).
#
# Usage:
#   ./install.sh [PATH...]       deploy (optionally only matching files)
#   ./install.sh --dry-run       show what would happen, change nothing
#   ./install.sh --check         report missing/differing files, change nothing
#   ./install.sh --doctor        check OS and dependencies, change nothing
#   ./install.sh --deps          offer to install missing packages (sudo)
#   ./install.sh --extras        also install Speyll fonts/cursors
#   ./install.sh --firefox       deploy Firefox userChrome.css + enable pref
#   ./install.sh --except PAT    exclude paths matching PAT
#
# Examples:
#   ./install.sh -eq.conf                # only EQ configs
#   ./install.sh .config/pipewire/       # only pipewire
#   ./install.sh --except waybar         # everything except waybar
#   ./install.sh --check .config/niri/   # check niri only

set -eu

SRC_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
DEST_HOME=$HOME
DRY_RUN=0; CHECK=0; DOCTOR=0; DEPS=0; EXTRAS=0; FIREFOX=0
FILTER=""; EXCEPT=""

usage() {
    awk 'NR < 2 { next } /^set -eu$/ { exit } { sub(/^# ?/, ""); print }' "$0"
}

while [ $# -gt 0 ]; do
    case $1 in
        --dry-run)  DRY_RUN=1 ;;
        --check)    CHECK=1 ;;
        --doctor)   DOCTOR=1 ;;
        --deps)     DEPS=1 ;;
        --extras)   EXTRAS=1 ;;
        --firefox)  FIREFOX=1 ;;
        --except)   EXCEPT="$EXCEPT $2"; shift ;;
        --help|-h)  usage; exit 0 ;;
        -*)         echo "install.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
        *)          FILTER="$FILTER $1" ;;
    esac
    shift
done

case $DEST_HOME in
    ''|/) echo "install.sh: refusing to run with an empty or root HOME" >&2; exit 1 ;;
esac

# Normalize trailing slashes so the same-directory guard cannot be bypassed.
while [ "$DEST_HOME" != / ]; do
    case $DEST_HOME in
        */) DEST_HOME=${DEST_HOME%/} ;;
        *)  break ;;
    esac
done

same_dir() {
    [ -d "$1" ] && [ -d "$2" ] &&
        [ "$(CDPATH='' cd -- "$1" 2>/dev/null && pwd -P)" = "$(CDPATH='' cd -- "$2" 2>/dev/null && pwd -P)" ]
}

if [ "$DEST_HOME" = "$SRC_DIR" ] || same_dir "$DEST_HOME" "$SRC_DIR"; then
    echo "install.sh: refusing to install the repo onto itself ($SRC_DIR)" >&2
    exit 1
fi

if [ "$CHECK" = 1 ] && [ "$DRY_RUN" = 1 ]; then
    echo "install.sh: warning: --dry-run ignored with --check" >&2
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
    case $1 in
        .config/pcmanfm-qt/default/recent-files.conf|\
        .config/gtk-2.0/gtkfilechooser.ini|\
        .config/session.local.env|\
        .config/niri/outputs.local.kdl|\
        .config/niri/session.kdl) return 0 ;;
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
        .config/qt5ct/qt5ct.conf|\
        .config/qt6ct/qt6ct.conf|\
        .config/pipewire/pipewire.conf.d/20-ath-m40x-eq.conf|\
        .config/pipewire/pipewire.conf.d/30-bt-jieli-eq.conf|\
        .config/pipewire/pipewire.conf.d/40-jbl-tune510bt-eq.conf) return 0 ;;
        *) return 1 ;;
    esac
}

is_chmod_file() {
    case $1 in
        .local/bin/*) return 0 ;;
        *) return 1 ;;
    esac
}

# rel -> 0 include, 1 exclude. EXCEPT wins over FILTER; empty FILTER means all.
matches_filter() {
    for p in $EXCEPT; do
        case $1 in *"$p"*) return 1 ;; esac
    done
    [ -z "$FILTER" ] && return 0
    for p in $FILTER; do
        case $1 in *"$p"*) return 0 ;; esac
    done
    return 1
}

# --- Helpers ----------------------------------------------------------------

info() { printf '%s\n' "$*"; }
warn() { printf 'install.sh: warning: %s\n' "$*" >&2; }

esc_home=$(printf '%s' "$DEST_HOME" | sed 's/[&|\\]/\\&/g')

render_template() { # rel dst
    sed "s|@HOME@|$esc_home|g" "$SRC_DIR/$1" > "$2"
}

deploy_one() { # rel
    rel=$1
    src=$SRC_DIR/$rel
    dst=$DEST_HOME/$rel

    if [ "$DRY_RUN" = 1 ]; then
        if is_template_file "$rel"; then
            info "would template $rel"
        else
            info "would copy $rel"
        fi
        return 0
    fi

    mkdir -p "$(dirname -- "$dst")"

    tmp=""
    if is_template_file "$rel"; then
        tmp=$(mktemp "${TMPDIR:-/tmp}/dotfiles.XXXXXX") || { warn "mktemp failed: $rel"; return 1; }
        if ! render_template "$rel" "$tmp" || ! chmod 644 "$tmp"; then
            rm -f "$tmp"; warn "template render failed: $rel"; return 1
        fi
        src=$tmp
    fi

    [ -L "$dst" ] && rm -f "$dst"
    if [ -d "$dst" ]; then
        [ -n "$tmp" ] && rm -f "$tmp"
        warn "$dst is a directory; skipping $rel"; return 1
    fi
    if ! cp "$src" "$dst"; then
        [ -n "$tmp" ] && rm -f "$tmp"
        warn "copy failed: $rel"; return 1
    fi
    [ -n "$tmp" ] && rm -f "$tmp"

    if is_chmod_file "$rel"; then
        chmod +x "$dst"
    fi
    return 0
}

check_one() { # rel -> 0 ok
    rel=$1
    dst=$DEST_HOME/$rel
    if [ ! -f "$dst" ]; then
        info "MISSING  $rel"; return 1
    fi
    if is_template_file "$rel"; then
        tmp=$(mktemp "${TMPDIR:-/tmp}/dotfiles.XXXXXX")
        render_template "$rel" "$tmp"
        cmp -s "$tmp" "$dst"; rc=$?
        rm -f "$tmp"
        [ $rc = 0 ] && return 0
        info "DIFFERS  $rel (templated)"; return 1
    fi
    cmp -s "$SRC_DIR/$rel" "$dst" || { info "DIFFERS  $rel"; return 1; }
    if is_chmod_file "$rel" && [ ! -x "$dst" ]; then
        info "NOT-EXEC $rel"; return 1
    fi
    return 0
}

# --- Firefox + generated session fragment -----------------------------------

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
            info "would install userChrome.css -> ${profile##*/}"
            [ "$FIREFOX" = 1 ] && info "would set legacy stylesheet pref in ${profile##*/}/user.js"
            continue
        fi
        mkdir -p "$(dirname -- "$dst")"
        cp "$src" "$dst" || { warn "firefox: copy failed into ${profile##*/}"; continue; }
        info "firefox: userChrome.css -> ${profile##*/}"
        if [ "$FIREFOX" = 1 ]; then
            pref=$profile/user.js
            if grep -q 'toolkit.legacyUserProfileCustomizations.stylesheets' "$pref" 2>/dev/null; then
                info "firefox: pref already in ${profile##*/}/user.js"
            else
                printf 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);\n' >> "$pref"
                info "firefox: pref enabled in ${profile##*/}/user.js"
            fi
        fi
    done
    if [ "$found" = 0 ]; then
        if [ "$DRY_RUN" = 1 ]; then
            info "no Firefox profile found"
        else
            warn "no Firefox profile found; copy userChrome.css manually and enable toolkit.legacyUserProfileCustomizations.stylesheets"
        fi
    fi
}

sync_session_fragment() {
    settings=$DEST_HOME/.local/bin/speshell-settings
    if [ "$DRY_RUN" = 1 ]; then
        info "would regenerate niri/session.kdl"
        return 0
    fi
    [ -x "$settings" ] || return 0
    # Do not pre-remove session.kdl: the generator mv-replaces atomically,
    # so a validation failure keeps the previous fragment intact.
    if ! HOME=$DEST_HOME XDG_CONFIG_HOME=$DEST_HOME/.config \
            "$settings" --sync >/dev/null 2>&1; then
        warn "session.kdl regeneration failed; previous fragment kept"
    fi
}

# --- Dependency checks ------------------------------------------------------

compute_missing() {
    missing_required=""
    for cmd in niri niri-session foot fuzzel fnott wl-paste dbus-update-activation-environment git; do
        command -v "$cmd" >/dev/null 2>&1 || missing_required="$missing_required $cmd"
    done
    missing_optional=""
    for cmd in waybar wlsunset cliphist gnome-keyring-daemon \
               brightnessctl playerctl wpctl curl setsid whiptail nmtui \
               bluetui swaybg mpvpaper openrgb tmux nvim swayidle swaylock \
               grim footclient fc-cache flock busctl; do
        command -v "$cmd" >/dev/null 2>&1 || missing_optional="$missing_optional $cmd"
    done
    if ! command -v magick >/dev/null 2>&1 && ! command -v convert >/dev/null 2>&1; then
        missing_optional="$missing_optional imagemagick"
    fi
}

distro_family() {
    [ "$(uname -s)" = "FreeBSD" ] && { echo freebsd; return; }
    _id=$(sed -n 's/^ID=//p' /etc/os-release 2>/dev/null | head -n1 | tr -d '"')
    case $_id in
        arch|cachyos|endeavouros|manjaro) echo arch; return ;;
        fedora) echo fedora; return ;;
        void) echo void; return ;;
    esac
    _like=$(sed -n 's/^ID_LIKE=//p' /etc/os-release 2>/dev/null | head -n1 | tr -d '"')
    case $_like in
        *arch*) echo arch ;;
        *fedora*) echo fedora ;;
        *) echo unknown ;;
    esac
}

deps_command() {
    _family=$(distro_family)
    DEPS_PKGS=""
    for cmd in $missing_required; do
        case $cmd in
            niri-session) _pkg=niri ;;
            wl-paste) _pkg=wl-clipboard ;;
            dbus-update-activation-environment)
                [ "$_family" = fedora ] && _pkg=dbus-tools || _pkg=dbus ;;
            *) _pkg=$cmd ;;
        esac
        case " $DEPS_PKGS " in
            *" $_pkg "*) ;;
            *) DEPS_PKGS="$DEPS_PKGS $_pkg" ;;
        esac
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
    [ -f /etc/os-release ] && info "distro: $(sed -n 's/^PRETTY_NAME=//p' /etc/os-release | head -n1 | tr -d '\"')"
    info "installing into: $DEST_HOME"

    compute_missing
    [ -n "$missing_required" ] && info "missing REQUIRED:$missing_required" || info "required deps: all found"
    [ -n "$missing_optional" ] && info "missing optional:$missing_optional" || info "optional deps: all found"
    [ -n "$missing_required$missing_optional" ] && \
        info "install hints: arch/cachyos=pacman, fedora=dnf, void=xbps-install, freebsd=pkg"

    info ""
    info "machine-specific values to audit before copying:"
    info "  .config/niri/outputs.kdl    monitor names, rotation, scale"
    info "  .config/niri/config.kdl     tablet/touch map-to-output"
    info "  .config/session.env         WALLPAPER_DIR, keyboard, night-light"
    info "  .config/pipewire/           headphone EQ profile"
    info "  templated by installer:     qt5ct/qt6ct conf, pipewire EQ confs (@HOME@)"

    if [ -n "$missing_required" ]; then
        deps_command
        if [ -n "$DEPS_CMD" ]; then
            info "install with: $DEPS_CMD"
        else
            info "unknown distro; needed packages:$DEPS_PKGS"
        fi
    fi

    if [ -f "$SRC_DIR/.config/mimeapps.list" ]; then
        for desktop in $(grep -oE '[A-Za-z0-9._-]+\.desktop' "$SRC_DIR/.config/mimeapps.list" | sort -u); do
            [ -f "$SRC_DIR/.local/share/applications/$desktop" ] && continue
            [ -f "$DEST_HOME/.local/share/applications/$desktop" ] && continue
            [ -f "/usr/share/applications/$desktop" ] && continue
            info "mimeapps: $desktop not shipped and not in /usr/share/applications"
        done
    fi

    _wall_dir=$DEST_HOME/Pictures/walls
    if [ -f "$DEST_HOME/.config/session.env" ]; then
        _wall_raw=$(sed -n 's/^WALLPAPER_DIR="\(.*\)"$/\1/p' "$DEST_HOME/.config/session.env" | head -n1)
        case $_wall_raw in
            '${XDG_PICTURES_DIR:-$HOME/Pictures}'/*)
                _wall_dir="${XDG_PICTURES_DIR:-$DEST_HOME/Pictures}/${_wall_raw##*/}" ;;
            '$HOME'/*) _wall_dir=$DEST_HOME/${_wall_raw#\$HOME/} ;;
            /*) _wall_dir=$_wall_raw ;;
            '') ;;
            *) _wall_dir=$DEST_HOME/$_wall_raw ;;
        esac
    fi
    [ -d "$_wall_dir" ] || info "wallpaper dir $_wall_dir does not exist yet"

    cursor_name=$(sed -n 's/^CURSOR="\(.*\)"$/\1/p' "$DEST_HOME/.config/session.env" 2>/dev/null | head -n1)
    if [ -n "$cursor_name" ] && [ ! -d "$DEST_HOME/.local/share/icons/$cursor_name" ]; then
        info "cursor theme $cursor_name not found (run --extras)"
    fi

    [ -z "$missing_required" ]
}

install_deps() {
    compute_missing
    if [ -z "$missing_required" ]; then
        info "all required dependencies present"
        return 0
    fi
    deps_command
    if [ -z "$DEPS_CMD" ]; then
        warn "unknown distro; install manually:$DEPS_PKGS"
        return 0
    fi
    info "missing required:$missing_required"
    info "would run: $DEPS_CMD"
    [ "$DRY_RUN" = 1 ] && return 0
    [ -t 0 ] || { warn "needs interactive terminal; run: $DEPS_CMD"; return 0; }
    command -v sudo >/dev/null || { warn "sudo not found; run: $DEPS_CMD"; return 0; }
    printf 'Run now with sudo? [y/N] '
    read -r _ans || _ans=""
    case $_ans in
        y|Y|yes|YES) $DEPS_CMD ;;
        *) info "skipped" ;;
    esac
}

# --- Extras (Speyll fonts/cursors) ------------------------------------------

install_extras_repo() { # url dest label
    _url=$1; _dest=$2; _label=$3
    if [ "$DRY_RUN" = 1 ]; then
        info "would install $_label from $_url"
        return 0
    fi
    mkdir -p "$_dest" || { warn "cannot create $_dest"; return 1; }
    _tmp=$(mktemp -d "${TMPDIR:-/tmp}/extras.XXXXXX")
    if ! GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$_url" "$_tmp" >/dev/null 2>&1; then
        rm -rf "$_tmp"
        warn "clone failed: $_label ($_url)"
        return 1
    fi
    for _e in "$_tmp"/* "$_tmp"/.[!.]*; do
        [ -e "$_e" ] || continue
        cp -R "$_e" "$_dest"/ || { rm -rf "$_tmp"; warn "copy failed: $_label"; return 1; }
    done
    rm -rf "$_tmp"
    info "extras: $_label installed"
    if [ "$_label" = fonts ] && command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f >/dev/null 2>&1 || warn "extras: fc-cache failed"
    fi
}

run_extras() {
    install_extras_repo "https://github.com/Speyll/fonts.git" \
        "$DEST_HOME/.local/share/fonts" fonts || warn "extras: fonts failed"
    install_extras_repo "https://github.com/Speyll/cursors.git" \
        "$DEST_HOME/.local/share/icons" cursors || warn "extras: cursors failed"

    [ "$DRY_RUN" = 1 ] && return 0
    cursor_name=$(sed -n 's/^CURSOR="\(.*\)"$/\1/p' "$DEST_HOME/.config/session.env" 2>/dev/null | head -n1)
    if [ -n "$cursor_name" ] && [ ! -d "$DEST_HOME/.local/share/icons/$cursor_name" ]; then
        warn "cursor theme $cursor_name not found after install"
    fi
    if ! find "$DEST_HOME/.local/share/fonts" -maxdepth 2 \( -name '*.ttf' -o -name '*.otf' \) 2>/dev/null | grep -q .; then
        warn "no font files found after install"
    fi
}

# --- Check extras -----------------------------------------------------------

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
    settings=$DEST_HOME/.local/bin/speshell-settings
    deployed=$DEST_HOME/.config/niri/session.kdl
    [ -x "$settings" ] && [ -f "$deployed" ] || return 0
    [ -f "$DEST_HOME/.config/session.env" ] || return 0
    grep -qE '^[[:space:]]*include[[:space:]]+(optional=true[[:space:]]+)?"session\.kdl"' \
        "$DEST_HOME/.config/niri/config.kdl" 2>/dev/null || return 0

    scratch=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-check.XXXXXX")
    mkdir -p "$scratch/.config/niri"
    cp "$DEST_HOME/.config/session.env" "$scratch/.config/session.env"
    [ -f "$DEST_HOME/.config/session.local.env" ] &&
        cp "$DEST_HOME/.config/session.local.env" "$scratch/.config/session.local.env"
    printf 'include "session.kdl"\n' > "$scratch/.config/niri/config.kdl"
    # NIRI_SOCKET='' so --sync doesn't reload a running compositor in check mode.
    if HOME=$scratch XDG_CONFIG_HOME=$scratch/.config NIRI_SOCKET='' \
            "$settings" --sync >/dev/null 2>&1; then
        if ! cmp -s "$scratch/.config/niri/session.kdl" "$deployed"; then
            info "DIFFERS  .config/niri/session.kdl (stale vs session.env)"
            failures=$((failures + 1))
        fi
    else
        info "SKIP     session.kdl coherence check"
    fi
    rm -rf "$scratch"
}

# --- Main -------------------------------------------------------------------

if [ "$DEPS" = 1 ]; then
    doctor || true
    install_deps
    exit 0
fi
if [ "$DOCTOR" = 1 ]; then
    doctor
    exit $?
fi

list=$(mktemp "${TMPDIR:-/tmp}/dotfiles.XXXXXX")
trap 'rm -f "$list"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

(cd "$SRC_DIR" && find . -path ./.git -prune -o -type f -print) \
    | sed 's|^\./||' | sort > "$list"

failures=0; deployed=0; skipped=0
SESSION_ENV=0
while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if is_root_excluded "$rel" || is_state_file "$rel" || is_junk_file "$rel" \
       || ! matches_filter "$rel"; then
        skipped=$((skipped + 1))
        continue
    fi
    if [ "$CHECK" = 1 ]; then
        check_one "$rel" || failures=$((failures + 1))
    else
        deploy_one "$rel" && deployed=$((deployed + 1)) || failures=$((failures + 1))
    fi
    [ "$rel" = ".config/session.env" ] && SESSION_ENV=1
done < "$list"

if [ "$CHECK" = 1 ]; then
    if [ -z "$FILTER" ] || [ "$FIREFOX" = 1 ]; then
        check_firefox
    fi
    if [ -z "$FILTER" ] || [ "$SESSION_ENV" = 1 ]; then
        check_fragment
    fi
    if [ "$failures" = 0 ]; then
        info "check: $DEST_HOME is in sync ($skipped excluded)"
        exit 0
    fi
    info "check: $failures file(s) missing or differing"
    exit 1
fi

if [ -z "$FILTER" ] || [ "$FIREFOX" = 1 ]; then
    deploy_firefox
fi
if [ -z "$FILTER" ] || [ "$SESSION_ENV" = 1 ]; then
    sync_session_fragment
fi

if [ "$DRY_RUN" = 1 ]; then
    [ "$EXTRAS" = 1 ] && run_extras
    info "dry-run: $deployed would deploy, $skipped excluded; nothing changed"
elif [ "$failures" -gt 0 ]; then
    info "done: $deployed deployed, $failures failed ($skipped excluded)"
    exit 1
else
    [ "$EXTRAS" = 1 ] && run_extras
    info "done: $deployed deployed ($skipped excluded)"
    fi
