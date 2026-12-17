#!/bin/bash
SCRIPTPATH="$( cd -- "$(dirname "$0")" >/dev/null 2>&1 || exit ; pwd -P )"
SYSTEM_DIR="${SCRIPTPATH}/system"
NEEDS_INSTALL=10

# The desktop user who owns the MCP servers and the repo checkout.
OWNER="${SUDO_USER:-$(id -un)}"

DO_POWER=""
DO_UFW=""
DO_DOCKER=""
DO_MEMORY="true"
DO_IO="true"
DO_NETWORK="true"
IO_REBENCH=""
IO_REMOVE=""
MCP_REMOVE=""

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

is_devcontainer() {
    [[ -n "${REMOTE_CONTAINERS:-}" ]] || [[ -n "${DEVCONTAINER:-}" ]] || [[ -n "${CODESPACES:-}" ]] || [[ -f "/.dockerenv" && -d "/workspaces" ]]
}

# A physical desktop, laptop, or convertible, as opposed to a server, VM, or container.
is_desktop_class() {
    [[ "$(uname -s)" == "Linux" ]] || return 1
    has_cmd systemd-detect-virt || return 1
    systemd-detect-virt --quiet && return 1
    is_devcontainer && return 1
    has_cmd hostnamectl || return 1
    case "$(hostnamectl chassis 2>/dev/null)" in
        desktop|laptop|convertible) return 0 ;;
        *) return 1 ;;
    esac
}

info() {
    echo -e "\e[36m$1\e[0m"
}

warn() {
    echo -e "\e[33m$1\e[0m"
}

# Source file, destination path, and mode for each installed file.
# Source files may contain @USER@ and @REPO@ placeholders.
# shellcheck disable=SC2034 # read through a nameref in targets_*
POWER_TARGETS=(
    "auto-power-profiles.sh:/usr/local/libexec/auto-power-profiles.sh:0755"
    "99-power-profile.rules:/etc/udev/rules.d/99-power-profile.rules:0644"
    "auto-power-profiles.service:/etc/systemd/system/auto-power-profiles.service:0644"
)

# shellcheck disable=SC2034 # read through a nameref in targets_*
UFW_TARGETS=(
    "ufw-mcp-rules.sh:/usr/local/libexec/ufw-mcp-rules:0755"
)

# shellcheck disable=SC2034 # read through a nameref in targets_*
DOCKER_TARGETS=(
    "docker-network-refresh.sh:/usr/local/libexec/docker-network-refresh:0755"
    "docker-network-refresh.service:/etc/systemd/system/docker-network-refresh.service:0644"
)

# shellcheck disable=SC2034 # read through a nameref in targets_*
MEMORY_TARGETS=(
    "99-dotfiles-memory.conf:/etc/sysctl.d/99-dotfiles-memory.conf:0644"
)

# shellcheck disable=SC2034 # read through a nameref in targets_*
NETWORK_TARGETS=(
    "99-dotfiles-network.conf:/etc/sysctl.d/99-dotfiles-network.conf:0644"
    "90-dotfiles-route-metrics.conf:/etc/NetworkManager/conf.d/90-dotfiles-route-metrics.conf:0644"
)

# shellcheck disable=SC2034 # read through a nameref in targets_*
IO_TARGETS=(
    "iocost.sh:/usr/local/libexec/dotfiles-iocost:0755"
    "dotfiles-iocost.service:/etc/systemd/system/dotfiles-iocost.service:0644"
)
IOCOST="${SYSTEM_DIR}/iocost.sh"
IOCOST_BIN="/usr/local/libexec/dotfiles-iocost"
IOCOST_UNIT="/etc/systemd/system/dotfiles-iocost.service"
IOCOST_STATE="/var/lib/dotfiles/iocost"

render() {
    sed -e "s|@USER@|${OWNER}|g" -e "s|@REPO@|${SCRIPTPATH}|g" "$1"
}

# Succeeds if any target is missing or differs from its rendered source.
targets_need_install() {
    local -n targets="$1"
    local entry src dest
    for entry in "${targets[@]}"; do
        IFS=: read -r src dest _ <<< "${entry}"
        if ! render "${SYSTEM_DIR}/${src}" | cmp -s - "${dest}"; then
            return 0
        fi
    done
    return 1
}

targets_install() {
    local -n targets="$1"
    local entry src dest mode tmp
    for entry in "${targets[@]}"; do
        IFS=: read -r src dest mode <<< "${entry}"
        if render "${SYSTEM_DIR}/${src}" | cmp -s - "${dest}"; then
            continue
        fi
        info "Installing ${dest}..."
        tmp="$(mktemp)" || return 1
        render "${SYSTEM_DIR}/${src}" > "${tmp}" || { rm -f "${tmp}"; return 1; }
        install -D --mode="${mode}" "${tmp}" "${dest}" || { rm -f "${tmp}"; return 1; }
        rm -f "${tmp}"
    done
}

power_needs_install() {
    targets_need_install POWER_TARGETS
}

power_install() {
    targets_install POWER_TARGETS || return 1
    systemctl daemon-reload || return 1
    udevadm control --reload || return 1
}

ufw_needs_install() {
    has_cmd ufw || return 1
    targets_need_install UFW_TARGETS && return 0
    "${SYSTEM_DIR}/ufw-mcp-rules.sh" --check
    [[ $? -eq ${NEEDS_INSTALL} ]]
}

ufw_install() {
    targets_install UFW_TARGETS || return 1
    /usr/local/libexec/ufw-mcp-rules
}

docker_needs_install() {
    targets_need_install DOCKER_TARGETS && return 0
    ! systemctl is-enabled --quiet docker-network-refresh.service 2>/dev/null
}

docker_install() {
    targets_install DOCKER_TARGETS || return 1
    systemctl daemon-reload || return 1
    systemctl enable docker-network-refresh.service || return 1
}

# The ufw rules and docker refresh unit only serve the MCP servers. The rules
# are deleted before the script that tracks them, so an interrupted removal can
# run again.
mcp_needs_remove() {
    local entry dest
    for entry in "${UFW_TARGETS[@]}" "${DOCKER_TARGETS[@]}"; do
        IFS=: read -r _ dest _ <<< "${entry}"
        [[ -e "${dest}" ]] && return 0
    done
    return 1
}

mcp_remove() {
    local entry dest
    if [[ -x /usr/local/libexec/ufw-mcp-rules ]] && has_cmd ufw; then
        /usr/local/libexec/ufw-mcp-rules --remove || return 1
    fi
    systemctl disable docker-network-refresh.service 2>/dev/null
    for entry in "${UFW_TARGETS[@]}" "${DOCKER_TARGETS[@]}"; do
        IFS=: read -r _ dest _ <<< "${entry}"
        rm -f "${dest}"
    done
    systemctl daemon-reload
}

# Prints "key value" for each setting in a sysctl file under system/.
sysctl_settings() {
    sed -n -E 's/^([a-z_.-]+)[[:space:]]*=[[:space:]]*([^[:space:]]+).*/\1 \2/p' "${SYSTEM_DIR}/$1"
}

# Succeeds if this kernel exposes every setting in the file and sysctl can apply them.
sysctl_can_install() {
    local key value
    has_cmd sysctl || return 1
    while read -r key value; do
        [[ -f "/proc/sys/${key//.//}" ]] || return 1
    done < <(sysctl_settings "$1")
}

# Succeeds if any setting in the file differs from the running kernel's value.
sysctl_differs() {
    local key value
    while read -r key value; do
        [[ "$(cat "/proc/sys/${key//.//}")" == "${value}" ]] || return 0
    done < <(sysctl_settings "$1")
    return 1
}

memory_can_install() {
    sysctl_can_install 99-dotfiles-memory.conf
}

memory_needs_install() {
    targets_need_install MEMORY_TARGETS && return 0
    sysctl_differs 99-dotfiles-memory.conf
}

memory_install() {
    targets_install MEMORY_TARGETS || return 1
    sysctl --quiet --load=/etc/sysctl.d/99-dotfiles-memory.conf
}

network_can_install() {
    has_cmd nmcli || return 1
    systemctl is-active --quiet NetworkManager.service 2>/dev/null || return 1
    sysctl_can_install 99-dotfiles-network.conf
}

network_needs_install() {
    targets_need_install NETWORK_TARGETS && return 0
    sysctl_differs 99-dotfiles-network.conf
}

network_install() {
    local dev type state
    targets_install NETWORK_TARGETS || return 1
    sysctl --quiet --load=/etc/sysctl.d/99-dotfiles-network.conf || return 1
    nmcli general reload conf || return 1
    # Reapplying redoes DHCP and routes, so a wired link that lost its default
    # route to a false address conflict gets it back with the new metric.
    while IFS=: read -r dev type state; do
        [[ "${type}" == "ethernet" && "${state}" == "connected" ]] || continue
        nmcli device reapply "${dev}" >/dev/null || warn "⚠️  Couldn't reapply ${dev}; reconnect it to use the new route metric."
    done < <(nmcli -t -f DEVICE,TYPE,STATE device)
}

io_needs_install() {
    targets_need_install IO_TARGETS && return 0
    systemctl is-enabled --quiet dotfiles-iocost.service 2>/dev/null || return 0
    [[ -n "${IO_REBENCH}" ]] && return 0
    "${IOCOST}" check
    [[ $? -eq ${NEEDS_INSTALL} ]]
}

io_install() {
    local wbt disk
    targets_install IO_TARGETS || return 1
    systemctl daemon-reload || return 1
    systemctl enable dotfiles-iocost.service || return 1
    if [[ -n "${IO_REBENCH}" ]] || ! "${IOCOST_BIN}" has-model; then
        if ! "${IOCOST_BIN}" bench; then
            if "${IOCOST_BIN}" has-model; then
                warn "⚠️  Keeping the previously benchmarked io.cost model."
            else
                warn "⚠️  Using the kernel's default io.cost model until a benchmark can run (re-run install.sh)."
            fi
        fi
    fi
    "${IOCOST_BIN}" apply || return 1
    read -r disk _ < <("${IOCOST_BIN}" disk)
    wbt="$(cat "/sys/block/${disk}/queue/wbt_lat_usec" 2>/dev/null)"
    if [[ "${wbt}" == "0" ]]; then
        info "Writeback throttling on ${disk} is off; io.cost handles it now."
    else
        warn "⚠️  Writeback throttling on ${disk} is still on (${wbt} µs)."
    fi
}

io_needs_remove() {
    [[ -e "${IOCOST_BIN}" || -e "${IOCOST_UNIT}" || -d "${IOCOST_STATE}" ]] && return 0
    "${IOCOST}" enabled 2>/dev/null
}

io_remove() {
    "${IOCOST}" off || warn "⚠️  Couldn't turn off io.cost on the root disk."
    systemctl disable dotfiles-iocost.service 2>/dev/null
    rm -f "${IOCOST_BIN}" "${IOCOST_UNIT}"
    rm -rf "${IOCOST_STATE}"
    rmdir /var/lib/dotfiles 2>/dev/null
    systemctl daemon-reload
}

usage() {
    echo "Usage: $0 [--power] [--ufw] [--docker | --remove-mcp] [--no-memory] [--no-network] [--no-io | --io-rebench | --remove-io]" >&2
    exit 2
}

for arg in "$@"; do
    case "${arg}" in
        --power) DO_POWER="true" ;;
        --ufw) DO_UFW="true" ;;
        --docker) DO_DOCKER="true" ;;
        --no-memory) DO_MEMORY="" ;;
        --no-network) DO_NETWORK="" ;;
        --no-io) DO_IO="" ;;
        --io-rebench) IO_REBENCH="true" ;;
        --remove-io) IO_REMOVE="true" ;;
        --remove-mcp) MCP_REMOVE="true" ;;
        *) usage ;;
    esac
done

if [[ -n "${IO_REMOVE}" && ( -z "${DO_IO}" || -n "${IO_REBENCH}" ) ]] \
    || [[ -z "${DO_IO}" && -n "${IO_REBENCH}" ]]; then
    usage
fi
[[ -n "${IO_REMOVE}" ]] && DO_IO=""
if [[ -n "${MCP_REMOVE}" && ( -n "${DO_UFW}" || -n "${DO_DOCKER}" ) ]]; then
    usage
fi

# Memory tuning is on by default, but only for desktop-class machines.
if [[ -n "${DO_MEMORY}" ]] && ! is_desktop_class; then
    DO_MEMORY=""
elif [[ -n "${DO_MEMORY}" ]] && ! memory_can_install; then
    warn "⚠️  This kernel or system lacks the memory sysctls (or sysctl). Skipping memory tuning."
    DO_MEMORY=""
fi

# Wired-over-Wi-Fi routing is on by default for desktop-class machines that use NetworkManager.
if [[ -n "${DO_NETWORK}" ]] && { ! is_desktop_class || ! network_can_install; }; then
    DO_NETWORK=""
fi

# io.cost is on by default too, for desktop-class machines whose root disk supports it.
if [[ -n "${DO_IO}" ]] && ! is_desktop_class; then
    DO_IO=""
elif [[ -n "${DO_IO}" ]] && ! io_reason="$("${IOCOST}" supported)"; then
    warn "⚠️  Skipping io.cost: ${io_reason}."
    DO_IO=""
fi

if [[ -n "${IO_REMOVE}" ]] && ! io_needs_remove; then
    IO_REMOVE=""
fi

if [[ -n "${MCP_REMOVE}" ]] && ! mcp_needs_remove; then
    MCP_REMOVE=""
fi

if [[ -z "${DO_POWER}" ]] && [[ -z "${DO_UFW}" ]] && [[ -z "${DO_DOCKER}" ]] && [[ -z "${DO_MEMORY}" ]] \
    && [[ -z "${DO_NETWORK}" ]] && [[ -z "${DO_IO}" ]] && [[ -z "${IO_REMOVE}" ]] && [[ -z "${MCP_REMOVE}" ]]; then
    exit 0
fi

if [[ "${EUID}" -ne 0 ]]; then
    needs=""
    if [[ -n "${DO_POWER}" ]] && power_needs_install; then
        echo "Power profile system files need to be installed."
        needs="true"
    fi
    if [[ -n "${DO_UFW}" ]] && ufw_needs_install; then
        echo "ufw rules for MCP ports need to be installed."
        needs="true"
    fi
    if [[ -n "${DO_DOCKER}" ]] && docker_needs_install; then
        echo "Docker refresh unit needs to be installed."
        needs="true"
    fi
    if [[ -n "${DO_MEMORY}" ]] && memory_needs_install; then
        echo "Memory reclaim and compaction settings need to be installed."
        needs="true"
    fi
    if [[ -n "${DO_NETWORK}" ]] && network_needs_install; then
        echo "Wired-over-Wi-Fi routing and ARP settings need to be installed."
        needs="true"
    fi
    if [[ -n "${DO_IO}" ]] && io_needs_install; then
        echo "io.cost needs to be installed, applied, or benchmarked."
        needs="true"
    fi
    if [[ -n "${IO_REMOVE}" ]]; then
        echo "io.cost needs to be removed."
        needs="true"
    fi
    if [[ -n "${MCP_REMOVE}" ]]; then
        echo "The ufw rules and docker refresh unit for the MCP servers need to be removed."
        needs="true"
    fi
    if [[ -n "${needs}" ]]; then
        exit "${NEEDS_INSTALL}"
    fi
    info "System files are up to date."
    exit 0
fi

if [[ -n "${DO_POWER}" ]]; then
    for cmd in systemctl udevadm powerprofilesctl; do
        has_cmd "${cmd}" || warn "⚠️  ${cmd} is not installed. Power profile automation will not work until it is."
    done
    if power_needs_install; then
        power_install || warn "⚠️  Failed to install power profile files."
        info "🎉 Power profile system files installed."
    fi
fi

if [[ -n "${DO_UFW}" ]] && ufw_needs_install; then
    ufw_install
    info "🎉 ufw rules for MCP ports installed."
fi

if [[ -n "${DO_DOCKER}" ]] && docker_needs_install; then
    docker_install || warn "⚠️  Failed to install docker refresh unit."
    info "🎉 Docker refresh unit installed."
fi

if [[ -n "${DO_MEMORY}" ]] && memory_needs_install; then
    if memory_install; then
        info "🎉 Memory reclaim and compaction settings installed."
    else
        warn "⚠️  Failed to install memory reclaim and compaction settings."
    fi
fi

if [[ -n "${DO_NETWORK}" ]] && network_needs_install; then
    if network_install; then
        info "🎉 Wired-over-Wi-Fi routing and ARP settings installed."
    else
        warn "⚠️  Failed to install wired-over-Wi-Fi routing and ARP settings."
    fi
fi

if [[ -n "${DO_IO}" ]] && io_needs_install; then
    if io_install; then
        info "🎉 io.cost installed and applied."
    else
        warn "⚠️  Failed to install or apply io.cost."
    fi
fi

if [[ -n "${IO_REMOVE}" ]]; then
    io_remove
    info "🎉 io.cost removed."
fi

if [[ -n "${MCP_REMOVE}" ]]; then
    if mcp_remove; then
        info "🎉 Removed the ufw rules and docker refresh unit for the MCP servers."
    else
        warn "⚠️  Failed to remove the ufw rules for the MCP servers."
    fi
fi
