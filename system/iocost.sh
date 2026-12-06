#!/bin/bash
# Configures the kernel's io.cost cgroup I/O controller for the disk that holds
# the root filesystem. Installed as /usr/local/libexec/dotfiles-iocost by
# install-system.sh; dotfiles-iocost.service runs "apply" at boot.
#
#   disk       print the root disk's name, MAJ:MIN, and stable ID
#   supported  succeed if io.cost can be used on the root disk (prints why not)
#   has-model  succeed if a benchmarked model is saved for the root disk
#   enabled    succeed if io.cost is enabled on the root disk
#   can-bench  succeed if a benchmark can run now (prints why not)
#   bench      measure the disk with fio and save its cost model (root)
#   apply      write the saved (or kernel default) model and enable QoS (root)
#   check      exit 0 if applied and current, 10 if apply or bench is needed
#   off        disable io.cost on the root disk and restore writeback throttling (root)

NEEDS_INSTALL=10
MODEL_DIR="/var/lib/dotfiles/iocost"
CGROUP="/sys/fs/cgroup"
BENCH_SECONDS=20
BENCH_FILE_SIZE_GIB=16
BENCH_MIN_FREE_GIB=20

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

info() {
    echo -e "\e[36m$1\e[0m"
}

warn() {
    echo -e "\e[33m$1\e[0m" >&2
}

# The whole disks under a mount point, one per line.
disks_under() {
    local source
    source="$(findmnt -nvo SOURCE --target "$1" 2>/dev/null)" || return 1
    [[ -b "${source}" ]] || return 1
    lsblk -nsro NAME,TYPE "${source}" 2>/dev/null | awk '$2 == "disk" { print $1 }' | sort -u
}

# Sets DISK, MAJMIN, and DISK_ID for the root filesystem's disk.
find_root_disk() {
    local disks
    disks="$(disks_under /)" || return 1
    [[ -n "${disks}" && "$(wc -l <<< "${disks}")" -eq 1 ]] || return 1
    DISK="${disks}"
    MAJMIN="$(cat "/sys/block/${DISK}/dev")" || return 1
    DISK_ID="$(udevadm info --query=property --name="/dev/${DISK}" 2>/dev/null \
        | sed -n 's/^ID_SERIAL=//p' | tr -c 'A-Za-z0-9_.\n-' '_')"
    [[ -n "${DISK_ID}" ]] || DISK_ID="${DISK}"
}

model_file() {
    echo "${MODEL_DIR}/${DISK_ID}.model"
}

# The saved model's parameters, such as "rbps=... wrandiops=...".
saved_model() {
    [[ -r "$(model_file)" ]] || return 1
    grep -v '^#' "$(model_file)" | head -n1
}

# The line io.cost.model or io.cost.qos shows for the root disk.
live_line() {
    grep "^${MAJMIN} " "${CGROUP}/$1" 2>/dev/null
}

supported() {
    local scheduler
    local cmd
    for cmd in findmnt lsblk udevadm; do
        has_cmd "${cmd}" || { echo "${cmd} is missing"; return 1; }
    done
    grep -qw io "${CGROUP}/cgroup.controllers" 2>/dev/null \
        || { echo "the cgroup v2 io controller isn't available"; return 1; }
    [[ -f "${CGROUP}/io.cost.qos" ]] \
        || { echo "this kernel was built without io.cost"; return 1; }
    find_root_disk \
        || { echo "the root filesystem isn't on exactly one whole disk"; return 1; }
    [[ "$(cat "/sys/block/${DISK}/queue/rotational")" == "0" ]] \
        || { echo "${DISK} is a rotating disk"; return 1; }
    scheduler="$(sed -n 's/.*\[\(.*\)\].*/\1/p' "/sys/block/${DISK}/queue/scheduler")"
    [[ "${scheduler}" != "bfq" ]] \
        || { echo "${DISK} uses BFQ, which already shares I/O between cgroups"; return 1; }
}

# Succeeds while a system battery is discharging.
on_battery() {
    local supply
    for supply in /sys/class/power_supply/*; do
        [[ "$(cat "${supply}/type" 2>/dev/null)" == "Battery" ]] || continue
        [[ "$(cat "${supply}/scope" 2>/dev/null)" == "Device" ]] && continue
        [[ "$(cat "${supply}/status" 2>/dev/null)" == "Discharging" ]] && return 0
    done
    return 1
}

bench_dir() {
    echo "/var/tmp/dotfiles-iocost"
}

# Checks that don't depend on the current load. Prints why a benchmark can't run.
can_bench_static() {
    local free
    has_cmd fio || { echo "fio isn't installed"; return 1; }
    on_battery && { echo "the machine is on battery"; return 1; }
    [[ "$(disks_under /var/tmp)" == "${DISK}" ]] \
        || { echo "/var/tmp isn't on ${DISK}"; return 1; }
    free="$(df --output=avail -B1 /var/tmp | tail -n1)"
    (( free >= BENCH_MIN_FREE_GIB * 1024 * 1024 * 1024 )) \
        || { echo "/var/tmp has less than ${BENCH_MIN_FREE_GIB} GiB free"; return 1; }
}

can_bench() {
    can_bench_static || return 1
    awk '/^some/ { split($2, a, "="); exit !(a[2] < 1.0) }' /proc/pressure/io \
        || { echo "the disk is busy (I/O pressure over 1%)"; return 1; }
}

# Runs one fio job and prints "bytes_per_sec iops" for the read or write side.
run_fio() {
    local side="$1"
    shift
    local out bw iops
    out="$(fio --name=iocost --ioengine=libaio --direct=1 --time_based \
        --runtime="${BENCH_SECONDS}" --ramp_time=3 --group_reporting \
        --output-format=terse --terse-version=3 "$@")" || return 1
    # Terse v3: fields 7/8 are read KiB/s and IOPS, 48/49 are write KiB/s and IOPS.
    if [[ "${side}" == "read" ]]; then
        bw="$(cut -d';' -f7 <<< "${out}" | tail -n1)"
        iops="$(cut -d';' -f8 <<< "${out}" | tail -n1)"
    else
        bw="$(cut -d';' -f48 <<< "${out}" | tail -n1)"
        iops="$(cut -d';' -f49 <<< "${out}" | tail -n1)"
    fi
    awk -v bw="${bw}" -v iops="${iops}" 'BEGIN {
        if (bw + 0 <= 0 || iops + 0 <= 0) exit 1
        printf "%d %d\n", bw * 1024, iops
    }'
}

bench() {
    local dir file reason rbps rseq rrand wbps wseq wrand tmp
    reason="$(can_bench)" || { warn "⚠️  Can't benchmark ${DISK}: ${reason}."; return 1; }
    dir="$(bench_dir)"
    file="${dir}/testfile"
    info "Benchmarking ${DISK} for io.cost (about 3 minutes, writes roughly 30–50 GB)..."

    local raw=(--filename="/dev/${DISK}" --readonly)
    read -r rbps _ < <(run_fio read "${raw[@]}" --rw=read --bs=4M --iodepth=16) || return 1
    read -r _ rseq < <(run_fio read "${raw[@]}" --rw=read --bs=4k --iodepth=64) || return 1
    read -r _ rrand < <(run_fio read "${raw[@]}" --rw=randread --bs=4k --iodepth=64) || return 1

    # Writes go to a file: no copy-on-write or compression, so Btrfs passes them straight down.
    rm -rf "${dir}"
    mkdir -p "${dir}" || return 1
    chattr +C "${dir}" 2>/dev/null
    local wr=(--filename="${file}" --size="${BENCH_FILE_SIZE_GIB}G")
    read -r wbps _ < <(run_fio write "${wr[@]}" --rw=write --bs=4M --iodepth=16) \
        && read -r _ wseq < <(run_fio write "${wr[@]}" --rw=write --bs=4k --iodepth=64) \
        && read -r _ wrand < <(run_fio write "${wr[@]}" --rw=randwrite --bs=4k --iodepth=64)
    local status=$?
    rm -rf "${dir}"
    [[ ${status} -eq 0 && -n "${rbps}" && -n "${rseq}" && -n "${rrand}" \
        && -n "${wbps}" && -n "${wseq}" && -n "${wrand}" ]] \
        || { warn "⚠️  The io.cost benchmark failed."; return 1; }

    mkdir -p "${MODEL_DIR}" || return 1
    tmp="$(mktemp "${MODEL_DIR}/.model.XXXXXX")" || return 1
    {
        echo "# io.cost model for ${DISK_ID}, measured $(date -Iseconds) with $(fio --version)."
        echo "rbps=${rbps} rseqiops=${rseq} rrandiops=${rrand} wbps=${wbps} wseqiops=${wseq} wrandiops=${wrand}"
    } > "${tmp}"
    chmod 0644 "${tmp}"
    mv -f "${tmp}" "$(model_file)"
    info "Saved $(model_file)."
}

apply() {
    local params
    if params="$(saved_model)"; then
        echo "${MAJMIN} ctrl=user model=linear ${params}" > "${CGROUP}/io.cost.model" || return 1
    else
        echo "${MAJMIN} ctrl=auto" > "${CGROUP}/io.cost.model" || return 1
    fi
    echo "${MAJMIN} enable=1 ctrl=auto" > "${CGROUP}/io.cost.qos"
}

check() {
    local params
    live_line io.cost.qos | grep -qw 'enable=1' || return "${NEEDS_INSTALL}"
    if params="$(saved_model)"; then
        [[ "$(live_line io.cost.model)" == "${MAJMIN} ctrl=user model=linear ${params}" ]] \
            || return "${NEEDS_INSTALL}"
    elif can_bench_static >/dev/null; then
        return "${NEEDS_INSTALL}"
    fi
    return 0
}

off() {
    if live_line io.cost.qos | grep -qw 'enable=1'; then
        echo "${MAJMIN} enable=0" > "${CGROUP}/io.cost.qos" || return 1
        echo "${MAJMIN} ctrl=auto" > "${CGROUP}/io.cost.model" || return 1
    fi
    # -1 restores the kernel's default writeback throttling target.
    echo -1 > "/sys/block/${DISK}/queue/wbt_lat_usec" 2>/dev/null
    return 0
}

case "${1:-}" in
    disk) find_root_disk && echo "${DISK} ${MAJMIN} ${DISK_ID}" ;;
    supported) supported ;;
    has-model) find_root_disk && saved_model >/dev/null ;;
    enabled) find_root_disk && live_line io.cost.qos | grep -qw 'enable=1' ;;
    can-bench) find_root_disk && can_bench ;;
    bench) find_root_disk && bench ;;
    apply) find_root_disk && apply ;;
    check) find_root_disk && check ;;
    off) find_root_disk && off ;;
    *)
        echo "Usage: $0 {disk|supported|has-model|enabled|can-bench|bench|apply|check|off}" >&2
        exit 2
        ;;
esac
