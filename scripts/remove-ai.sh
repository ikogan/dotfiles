#!/bin/bash
#
# remove-ai — undo the user-level MCP and coding-agent setup that install.sh and
# setup-mcp put in place. install.sh runs it when DOTFILES_NO_AI=1 is set in
# ~/.dotfilesrc (install.sh --no-ai sets it); the root-owned ufw rules and
# docker refresh unit are removed by install-system.sh --remove-mcp.
#
# Removes:
#   - the MCP servers listed in harness/config.yaml from the OpenCode, Claude
#     Code and Copilot CLI configs (the rest of those configs is kept)
#   - the MCP systemd user units, their launchers, binaries and yq
#   - ~/.config/mcp (including the Grafana token) and the UniFi MCP virtualenv
#   - the agent-dev launchers and the skill and instruction links into this repo
#
# Left alone: the agent CLIs themselves, Copilot in Neovim and Vim, and tokens
# in the keyring (list them with: secret-tool search --all service gitea-mcp).
#
# Usage:
#   remove-ai

set -uo pipefail

info() { printf 'remove-ai: %s\n' "$*"; }
warn() { printf 'remove-ai: warning: %s\n' "$*" >&2; }
has_cmd() { command -v "$1" >/dev/null 2>&1; }

SELF="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")"
REPO_DIR="$(cd "$(dirname "${SELF}")/.." && pwd -P)"
CONFIG_HOME="${XDG_CONFIG_HOME:-${HOME}/.config}"
SYSTEMD_DIR="${CONFIG_HOME}/systemd/user"
BIN_DIR="${HOME}/.local/bin"
COPILOT_DIR="${COPILOT_HOME:-${HOME}/.copilot}"
OPENCODE_CONFIG="${CONFIG_HOME}/opencode/opencode.json"
COPILOT_MCP_CONFIG="${COPILOT_DIR}/mcp-config.json"
CLAUDE_JSON="${CLAUDE_CONFIG_DIR:-${HOME}}/.claude.json"

UNITS=(kubernetes-mcp-server mcp-grafana gitea-mcp rancher-login-watch mcp-rebind
    unifi-network-mcp unifi-protect-mcp keyring-ready)
BINARIES=(mcp-grafana kubernetes-mcp-server gitea-mcp gitea-mcp-run unifi-mcp-run
    keyring-ready rancher-login-watch)
# Links install.sh makes into scripts/; tmux-agent-layout stays because the
# tmux config runs it on every attach and resize.
REPO_LINKS=(agent-dev opencode-dev claude-dev copilot-dev setup-mcp)

# Server names under mcp.servers in harness/config.yaml, read without yq.
server_names() {
    awk '
        /^[^ #]/ { in_mcp = ($0 ~ /^mcp:/); in_servers = 0; next }
        in_mcp && /^  [^ #]/ { in_servers = ($0 ~ /^  servers:/); next }
        in_servers && match($0, /^    [A-Za-z0-9_-]+:/) { print substr($0, 5, RLENGTH - 5) }
    ' "${REPO_DIR}/harness/config.yaml"
}

# Removes the named keys from one object in a JSON file, keeping the rest.
json_drop() {
    local file="$1" path="$2" names="$3" tmp
    [[ -f "${file}" ]] || return 0
    has_cmd jq || { warn "jq not found; remove the MCP servers from ${file} by hand."; return 0; }
    tmp="$(mktemp)"
    if jq --argjson n "${names}" "if ${path} then ${path} |= with_entries(select(.key as \$k | \$n | index(\$k) | not)) else . end" \
        "${file}" > "${tmp}"; then
        if cmp -s "${tmp}" "${file}"; then
            rm -f "${tmp}"
        else
            chmod --reference="${file}" "${tmp}" 2>/dev/null
            mv "${tmp}" "${file}" && info "removed the MCP servers from ${file}"
        fi
    else
        rm -f "${tmp}"
        warn "failed to update ${file}"
    fi
}

# Removes path if it's a symlink into this repo.
unlink_repo() {
    [[ -L "$1" && "$(readlink "$1")" == "${REPO_DIR}"/* ]] && rm -f "$1"
}

mapfile -t NAMES < <(server_names)
if [[ "${#NAMES[@]}" -gt 0 ]]; then
    NAMES_JSON="$(printf '%s\n' "${NAMES[@]}" | jq -R . | jq -sc . 2>/dev/null || printf '[]')"
    json_drop "${OPENCODE_CONFIG}" ".mcp.servers" "${NAMES_JSON}"
    json_drop "${OPENCODE_CONFIG}" ".mcp" "${NAMES_JSON}"
    json_drop "${COPILOT_MCP_CONFIG}" ".mcpServers" "${NAMES_JSON}"
    CLAUDE_BIN="$(command -v claude 2>/dev/null || printf '%s' "${BIN_DIR}/claude")"
    if [[ -x "${CLAUDE_BIN}" && -f "${CLAUDE_JSON}" ]] && has_cmd jq; then
        for name in "${NAMES[@]}"; do
            if jq -e --arg n "${name}" '.mcpServers[$n]' "${CLAUDE_JSON}" >/dev/null 2>&1; then
                if "${CLAUDE_BIN}" mcp remove -s user "${name}" >/dev/null 2>&1; then
                    info "removed the ${name} MCP server from Claude Code"
                else
                    warn "failed to remove the ${name} MCP server from Claude Code"
                fi
            fi
        done
    fi
fi

if has_cmd systemctl && systemctl --user show-environment >/dev/null 2>&1; then
    for unit in "${UNITS[@]}"; do
        systemctl --user disable --now "${unit}.service" >/dev/null 2>&1
    done
    systemctl --user disable --now mcp-rebind.timer >/dev/null 2>&1
fi
removed_units=""
for file in "${UNITS[@]/%/.service}" mcp-rebind.timer; do
    if [[ -e "${SYSTEMD_DIR}/${file}" ]]; then
        rm -f "${SYSTEMD_DIR}/${file}"
        removed_units=1
    fi
done
if [[ -n "${removed_units}" ]]; then
    info "removed the MCP systemd user units"
    has_cmd systemctl && systemctl --user daemon-reload >/dev/null 2>&1
fi

for bin in "${BINARIES[@]}"; do
    [[ -e "${BIN_DIR}/${bin}" ]] && rm -f "${BIN_DIR}/${bin}" && info "removed ${BIN_DIR}/${bin}"
done
# install.sh only installs yq into ~/.local/bin for setup-mcp.
if [[ -x "${BIN_DIR}/yq" ]] && "${BIN_DIR}/yq" --version 2>/dev/null | grep -q mikefarah; then
    rm -f "${BIN_DIR}/yq" && info "removed ${BIN_DIR}/yq"
fi
for link in "${REPO_LINKS[@]}"; do
    unlink_repo "${BIN_DIR}/${link}"
done

for dir in "${CONFIG_HOME}/mcp" "${HOME}/.local/share/unifi-mcp"; do
    [[ -e "${dir}" ]] && rm -rf "${dir}" && info "removed ${dir}"
done

for link in "${HOME}/.claude/skills"/* "${COPILOT_DIR}/skills"/* \
    "${HOME}/.claude/CLAUDE.md" "${COPILOT_DIR}/copilot-instructions.md"; do
    unlink_repo "${link}"
done

info "done. Keyring tokens for the MCP servers are left in place."
