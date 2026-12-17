#!/bin/bash
#
# set-monospace-font — use one fixed-width font everywhere the desktop picks one.
#
#   - fontconfig: the "monospace" alias, which kitty, Alacritty, GTK 3 apps,
#     browsers and most other apps ask for
#   - GNOME: org.gnome.desktop.interface monospace-font-name, read by GTK 4,
#     libadwaita and sandboxed apps through the portal
#   - qt6ct and qt5ct: the "Fixed width" font Qt apps get as their system fixed
#     font (KeePassXC's password field, for one)
#   - KDE: the "fixed" font in kdeglobals, when the file exists
#
# If the font isn't installed and it's a Nerd Font, its archive is downloaded
# from the Nerd Fonts release into ~/.local/share/fonts.
#
# Usage:
#   set-monospace-font.sh [family] [size]
#
# Defaults come from DOTFILES_MONOSPACE_FONT, DOTFILES_MONOSPACE_SIZE and
# DOTFILES_MONOSPACE_NERD_ARCHIVE (the Nerd Fonts archive name that holds the
# family), which can be set in ~/.dotfilesrc.

set -uo pipefail

info() { printf 'set-monospace-font: %s\n' "$*"; }
warn() { printf 'set-monospace-font: warning: %s\n' "$*" >&2; }
has_cmd() { command -v "$1" >/dev/null 2>&1; }

if [[ -f "${HOME}/.dotfilesrc" ]]; then
    # shellcheck disable=SC1091
    . "${HOME}/.dotfilesrc"
fi

FAMILY="${1:-${DOTFILES_MONOSPACE_FONT:-CaskaydiaCove Nerd Font Mono}}"
SIZE="${2:-${DOTFILES_MONOSPACE_SIZE:-11}}"
NERD_ARCHIVE="${DOTFILES_MONOSPACE_NERD_ARCHIVE:-CascadiaCode}"
CONFIG_HOME="${XDG_CONFIG_HOME:-${HOME}/.config}"
FONT_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/fonts"

if ! has_cmd fc-list; then
    warn "fontconfig (fc-list) not found; nothing to set."
    exit 0
fi

font_installed() {
    fc-list : family | tr ',' '\n' | grep -xF "${FAMILY}" >/dev/null
}

install_nerd_font() {
    if [[ "${FAMILY}" != *"Nerd Font"* ]]; then
        return 1
    fi
    if ! has_cmd curl || ! has_cmd tar; then
        warn "curl and tar are needed to download ${NERD_ARCHIVE} from Nerd Fonts."
        return 1
    fi
    local url="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/${NERD_ARCHIVE}.tar.xz"
    local dest="${FONT_DIR}/NerdFonts/${NERD_ARCHIVE}"
    local tmp
    tmp="$(mktemp -d)"
    info "Downloading ${NERD_ARCHIVE} from Nerd Fonts..."
    if curl -fsSL "${url}" -o "${tmp}/fonts.tar.xz" \
        && mkdir -p "${tmp}/x" \
        && tar -xJf "${tmp}/fonts.tar.xz" -C "${tmp}/x"; then
        mkdir -p "${dest}"
        find "${tmp}/x" -type f \( -name '*.ttf' -o -name '*.otf' \) -exec cp -f {} "${dest}/" \;
        rm -rf "${tmp}"
        fc-cache -f "${FONT_DIR}" >/dev/null 2>&1
        return 0
    fi
    rm -rf "${tmp}"
    warn "Failed to download ${url}."
    return 1
}

if ! font_installed; then
    if ! install_nerd_font || ! font_installed; then
        warn "${FAMILY} isn't installed; leaving the monospace font settings alone."
        exit 0
    fi
fi

# Sets key=value in [section] of an INI file, adding the section or key if it's missing.
ini_set() {
    local file="$1" section="$2" key="$3" value="$4"
    mkdir -p "$(dirname "${file}")"
    touch "${file}"
    local tmp
    tmp="$(mktemp)"
    awk -v section="[${section}]" -v key="${key}" -v line="${key}=${value}" '
        function flush() { if (in_section && !done) { print line; done = 1 } }
        /^\[.*\]$/ { flush(); in_section = ($0 == section); print; next }
        in_section && index($0, key "=") == 1 { if (!done) print line; done = 1; next }
        { print }
        END {
            flush()
            if (!done) { print ""; print section; print line }
        }
    ' "${file}" > "${tmp}" && cat "${tmp}" > "${file}"
    rm -f "${tmp}"
}

info "Using ${FAMILY} ${SIZE}."

FONTCONFIG_FILE="${CONFIG_HOME}/fontconfig/conf.d/30-dotfiles-monospace.conf"
mkdir -p "$(dirname "${FONTCONFIG_FILE}")"
FAMILY_XML="${FAMILY//&/&amp;}"
FAMILY_XML="${FAMILY_XML//</&lt;}"
cat > "${FONTCONFIG_FILE}" <<EOF
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<!-- Written by dotfiles scripts/set-monospace-font.sh; rerun it to change. -->
<fontconfig>
  <alias binding="strong">
    <family>monospace</family>
    <prefer>
      <family>${FAMILY_XML}</family>
    </prefer>
  </alias>
</fontconfig>
EOF
fc-cache >/dev/null 2>&1 || true
MATCHED="$(fc-match -f '%{family[0]}' monospace)"
if [[ "${MATCHED}" != "${FAMILY}" ]]; then
    warn "fontconfig still resolves monospace to ${MATCHED}; another config may override it."
fi

if has_cmd gsettings && gsettings list-schemas 2>/dev/null | grep -x org.gnome.desktop.interface >/dev/null; then
    gsettings set org.gnome.desktop.interface monospace-font-name "${FAMILY} ${SIZE}" \
        || warn "Failed to set the GNOME monospace font (no session bus?)."
fi

# Qt serializes a QFont as family,pointSize,pixelSize,styleHint,weight,... and
# the format changed between Qt 5 and Qt 6.
QT6_FONT="\"${FAMILY},${SIZE},-1,5,400,0,0,0,0,0,0,0,0,0,0,1\""
QT5_FONT="\"${FAMILY},${SIZE},-1,5,50,0,0,0,0,0\""
if has_cmd qt6ct || [[ -d "${CONFIG_HOME}/qt6ct" ]]; then
    ini_set "${CONFIG_HOME}/qt6ct/qt6ct.conf" Fonts fixed "${QT6_FONT}"
fi
if has_cmd qt5ct || [[ -d "${CONFIG_HOME}/qt5ct" ]]; then
    ini_set "${CONFIG_HOME}/qt5ct/qt5ct.conf" Fonts fixed "${QT5_FONT}"
fi
if [[ -f "${CONFIG_HOME}/kdeglobals" ]]; then
    ini_set "${CONFIG_HOME}/kdeglobals" General fixed "${FAMILY},${SIZE},-1,5,400,0,0,0,0,0,0,0,0,0,0,1"
fi

info "Done. Restart open apps to pick up the font."
