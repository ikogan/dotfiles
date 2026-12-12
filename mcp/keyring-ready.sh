#!/bin/bash
# vim: set ft=sh ts=2 sw=2 et:
#
# keyring-ready — run by keyring-ready.service before the MCP servers that read
# secrets from the libsecret keyring (gitea-mcp, unifi-*-mcp).
#
# At login, pam_gnome_keyring unlocks the login keyring with the password just
# typed. If several clients ask gnome-keyring for secrets at that same moment,
# each one makes it unlock the Default keyring (whose password is stored in the
# login keyring), and gnome-keyring 51 can abort on the overlapping unlocks
# (gkd-secret-unlock.c: "assertion failed: (!self->current)"). systemd restarts
# it, but the new daemon starts locked: PAM hands over the password only once.
#
# So this waits until the login keyring reports unlocked, then unlocks the
# default collection once, by itself. The servers start after it. Nothing here
# auto-starts the secrets service over D-Bus: that would spawn an extra
# gnome-keyring-daemon beside the one systemd runs. On timeout it warns and
# exits 0, so the servers still start (and retry on their own).

set -uo pipefail

TIMEOUT="${KEYRING_READY_TIMEOUT:-90}"
SECRETS=org.freedesktop.secrets
BASE=/org/freedesktop/secrets

info() { printf 'keyring-ready: %s\n' "$*"; }
warn() { printf 'keyring-ready: warning: %s\n' "$*" >&2; }
has_cmd() { command -v "$1" >/dev/null 2>&1; }

has_cmd busctl || { warn "busctl not found; not waiting for the keyring"; exit 0; }

bus() { busctl --user --auto-start=no "$@" 2>/dev/null; }

# "b false" -> unlocked; anything else (locked, no daemon yet) -> not yet.
unlocked() {
  [[ "$(bus get-property "$SECRETS" "$1" org.freedesktop.Secret.Collection Locked)" == "b false" ]]
}

deadline=$((SECONDS + TIMEOUT))
until unlocked "$BASE/collection/login"; do
  if ((SECONDS >= deadline)); then
    warn "the login keyring is still locked after ${TIMEOUT}s; starting anyway"
    exit 0
  fi
  sleep 0.5
done
info "login keyring unlocked"

# The default collection (an alias; usually "Default keyring" or "login").
default="$(bus call "$SECRETS" "$BASE" org.freedesktop.Secret.Service ReadAlias s default)"
default="${default#o \"}"
default="${default%\"}"
if [[ -z "$default" || "$default" == "/" ]]; then
  info "no default collection; nothing more to unlock"
  exit 0
fi
if unlocked "$default"; then
  info "default collection $default already unlocked"
  exit 0
fi

# Unlock returns the collections it unlocked and a prompt object ("/" when
# none is needed). Running the prompt is what makes gnome-keyring try the
# password stored in the login keyring; it shows a dialog only if that fails.
reply="$(bus call "$SECRETS" "$BASE" org.freedesktop.Secret.Service Unlock ao 1 "$default")"
prompt="${reply##* \"}"
prompt="${prompt%\"}"
if [[ -n "$prompt" && "$prompt" != "/" ]]; then
  bus call "$SECRETS" "$prompt" org.freedesktop.Secret.Prompt Prompt s "" >/dev/null
  deadline=$((SECONDS + TIMEOUT))
  until unlocked "$default" || ((SECONDS >= deadline)); do sleep 0.5; done
  unlocked "$default" || bus call "$SECRETS" "$prompt" org.freedesktop.Secret.Prompt Dismiss >/dev/null
fi
if unlocked "$default"; then
  info "unlocked the default collection $default"
else
  warn "the default collection $default is still locked; starting anyway"
fi
exit 0
