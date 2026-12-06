#!/usr/bin/env bash
# unifi-mcp-run — start a sirkirby/unifi-mcp server (network or protect) as a
# read-only Streamable HTTP service for the systemd units.
#
# Usage: unifi-mcp-run <network|protect> <bind-host> <port>
#
# UNIFI_HOST (the console's address) and UNIFI_USERNAME (a local UniFi OS
# account, not a Ubiquiti SSO one) come from the environment or ~/.dotfilesrc.
# The password and the HTTP bearer token are read from the libsecret keyring
# and passed in the environment only:
#   password: service=unifi-mcp       url=https://$UNIFI_HOST
#   token:    service=unifi-mcp-http  url=http://localhost:<port>
# The token is generated on first start; setup-mcp copies it into the agent
# configs.

set -uo pipefail

die() { echo "unifi-mcp-run: $*" >&2; exit 1; }

[[ $# -eq 3 ]] || die "usage: unifi-mcp-run <network|protect> <bind-host> <port>"
server="$1" bind="$2" port="$3"
case "$server" in
  network|protect) ;;
  *) die "unknown server '$server'; expected network or protect" ;;
esac

if [[ ( -z "${UNIFI_HOST:-}" || -z "${UNIFI_USERNAME:-}" ) && -f "$HOME/.dotfilesrc" ]]; then
  # shellcheck disable=SC1091
  . "$HOME/.dotfilesrc"
fi
[[ -n "${UNIFI_HOST:-}" ]] || die "UNIFI_HOST is not set; add it to ~/.dotfilesrc"
[[ -n "${UNIFI_USERNAME:-}" ]] || die "UNIFI_USERNAME is not set; add it to ~/.dotfilesrc"

password="$(secret-tool lookup service unifi-mcp url "https://$UNIFI_HOST")"
[[ -n "$password" ]] || die "no password in the keyring; store it with:
  secret-tool store --label='unifi-mcp password' service unifi-mcp url https://$UNIFI_HOST"

token_url="http://localhost:$port"
token="$(secret-tool lookup service unifi-mcp-http url "$token_url")"
if [[ -z "$token" ]]; then
  token="$(od -An -tx1 -N32 /dev/urandom | tr -d ' \n')"
  printf '%s' "$token" | secret-tool store --label="unifi-$server MCP token" \
    service unifi-mcp-http url "$token_url" || die "failed to store the HTTP token in the keyring"
  echo "unifi-mcp-run: generated the HTTP token for unifi-$server; run setup-mcp --translate-only to give it to the agents" >&2
fi

bin="$HOME/.local/share/unifi-mcp/venv/bin/unifi-$server-mcp"
[[ -x "$bin" ]] || die "$bin is missing; re-run install.sh"

# Read-only: UNIFI_READ_ONLY denies every create, update and delete before any
# UNIFI_POLICY_* gate is read, and the server refuses to register a mutating
# tool that skips the gate. Inherited permission settings are dropped too, and
# the gates are set to false as a second layer.
while IFS= read -r var; do
  unset "$var"
done < <(compgen -e | grep -E '^UNIFI_(POLICY|PERMISSIONS)_|_READ_ONLY$|_TOOL_PERMISSION_MODE$|^UNIFI_AUTO_CONFIRM$')

upper="${server^^}"
export UNIFI_READ_ONLY=true "UNIFI_${upper}_READ_ONLY=true"
for action in CREATE UPDATE DELETE; do
  export "UNIFI_POLICY_${action}=false" "UNIFI_POLICY_${upper}_${action}=false"
done

export UNIFI_HOST UNIFI_USERNAME UNIFI_PASSWORD="$password" \
  UNIFI_MCP_HTTP_ENABLED=true UNIFI_MCP_HTTP_FORCE=true UNIFI_MCP_STDIO_ENABLED=false \
  UNIFI_MCP_HTTP_TRANSPORT=streamable-http UNIFI_MCP_HOST="$bind" UNIFI_MCP_PORT="$port" \
  UNIFI_MCP_ALLOWED_HOSTS="localhost,127.0.0.1,$bind" \
  UNIFI_MCP_HTTP_AUTH_TOKEN="$token"
exec "$bin" </dev/null
