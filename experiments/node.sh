#!/usr/bin/env bash
# Node-local operations, run on the node they act on (the experiment scripts call
# them locally and on the peer over ssh). Needs sudo.
#
#   experiments/node.sh setup <design>      program the U280 with bitstreams/<design> and load the driver
#   experiments/node.sh teardown            unload the driver
#   experiments/node.sh nstats              RoCE counters of the U280 (one "key value" per line)
#   experiments/node.sh hugepages <n>       make sure <n> free 2 MiB pages exist on the U280's NUMA node
#   experiments/node.sh start <name> <log> <cmd...>   start a program in the background, pinned, as root
#   experiments/node.sh wait-for <name> <regex> <secs> wait until the program's log matches
#   experiments/node.sh stop <name>         stop a program started with "start"
#   experiments/node.sh info                node, NUMA node, cores used, driver state
#   experiments/node.sh cpu-paper|cpu-restore   CPU frequency boost off as in the paper / back to what it was
source "$(dirname "$0")/lib/env.sh"
in_nix_shell "$@"
set -u

DRIVER_KO=$BUILD/jigsaw_coyote.ko
DRIVER=jigsaw_coyote
RUN_DIR=/tmp/jigsaw-ae-$(id -un)
mkdir -p "$RUN_DIR"

sysfs() {   # the sysfs directory of our driver (it drives only the U280)
    local d=(/sys/kernel/jigsaw_sysfs_*)
    [ ${#d[@]} -eq 1 ] && [ -e "${d[0]}" ] && echo "${d[0]}"
}

u280_here() {   # a Xilinx function at U280_BDF below U280_PORT
    local d=/sys/bus/pci/devices/$U280_BDF
    [ -e "$d" ] && [ "$(cat $d/vendor)" = 0x10ee ] && [ "$(basename "$(dirname "$(readlink -f $d)")")" = "$U280_PORT" ]
}

port_revive() {   # wake the U280's root port, take it out of secondary bus reset, rescan
    local s=/sys/bus/pci/devices/$U280_PORT
    echo on | sudo tee $s/power/control >/dev/null
    echo 0  | sudo tee $s/d3cold_allowed >/dev/null 2>&1
    sudo setpci -s "$U280_PORT" BRIDGE_CONTROL=0012
    sleep 2; echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 2
}

unload_driver() {   # our own driver only; other drivers (other cards, other users) are never touched
    if grep -q "^$DRIVER " /proc/modules; then
        log "unloading $DRIVER"
        sudo rmmod "$DRIVER" || die "cannot unload $DRIVER (still in use?)"
    fi
}

release_u280() {   # detach the U280 from whatever other driver claimed it (device only, not the module)
    local drv
    [ -e /sys/bus/pci/devices/$U280_BDF/driver ] || return 0
    drv=$(basename "$(readlink -f /sys/bus/pci/devices/$U280_BDF/driver)")
    [ "$drv" = "$DRIVER" ] && return 0
    log "U280 is bound to $drv: unbinding the U280 from it (the $drv module stays loaded)"
    echo "$U280_BDF" | sudo tee /sys/bus/pci/devices/$U280_BDF/driver/unbind >/dev/null
}

setup() {
    local design=$1 bit
    bit=$BITSTREAMS/$design/cyt_top.bit
    [ -f "$bit" ] || die "no bitstream $bit"
    [ -f "$DRIVER_KO" ] || die "no driver $DRIVER_KO: run ./setup.sh first"
    log "setup $design ($(md5sum < "$bit" | cut -c1-8)) on $HOST, U280 $U280_BDF"
    [ -e /sys/bus/pci/devices/$U280_PORT ] || die "the U280's root port $U280_PORT is missing on $HOST: the card did not
       link when $HOST booted. Recovery: program it over JTAG, then warm-reboot $HOST (see README)."
    unload_driver
    release_u280
    # off the bus while it is reprogrammed (only if it really is the U280)
    u280_here && echo 1 | sudo tee /sys/bus/pci/devices/$U280_BDF/remove >/dev/null
    echo on | sudo tee /sys/bus/pci/devices/$U280_PORT/power/control >/dev/null
    pkill -u "$(id -un)" -x hw_server 2>/dev/null   # only our own JTAG server
    local out
    out=$(timeout 300 xilinx-shell -c "cd $RUN_DIR && vivado -mode batch -nolog -nojournal -notrace \
              -source $AE_DIR/lib/program_u280.tcl -tclargs $bit" 2>&1)
    echo "$out" | grep -E 'SELECTED|PROGRAMMED|ERROR' >&2
    echo "$out" | grep -q PROGRAMMED || die "JTAG programming failed"
    u280_here && echo 1 | sudo tee /sys/bus/pci/devices/$U280_BDF/remove >/dev/null
    echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 2
    u280_here || { log "U280 not back after rescan, reviving its root port"; port_revive; }
    u280_here || die "the U280 did not come back at $U280_BDF (a warm reboot of $HOST is needed; the image stays programmed)"
    # Another driver (e.g. a stock coyote_driver loaded for another card, or Loom's) may claim the
    # U280 on the rescan: take the U280 alone from it, then load ours with this node's identity and
    # make sure the U280 is bound to it.
    sudo udevadm settle --timeout=30 2>/dev/null || sleep 5
    release_u280
    echo "$DRIVER" | sudo tee /sys/bus/pci/devices/$U280_BDF/driver_override >/dev/null
    sudo insmod "$DRIVER_KO" ip_addr=0x${FPGA_IP[$HOST]} mac_addr=${FPGA_MAC[$HOST]} || die "insmod failed (see dmesg)"
    sleep 1
    if [ "$(basename "$(readlink -f /sys/bus/pci/devices/$U280_BDF/driver 2>/dev/null)")" != "$DRIVER" ]; then
        release_u280
        echo "$U280_BDF" | sudo tee /sys/bus/pci/drivers/$DRIVER/bind >/dev/null
        sleep 1
    fi
    sysfs >/dev/null || die "driver loaded but no single Coyote sysfs entry"
    [ "$(basename "$(readlink -f /sys/bus/pci/devices/$U280_BDF/driver)")" = "$DRIVER" ] || die "U280 not bound to $DRIVER"
    log "setup done: $design, device $(cat /sys/bus/pci/devices/$U280_BDF/device), $(sudo cat "$(sysfs)/cyt_attr_ip")"
}

nstats() {   # "psn_drop N" and "retrans N" (plus the raw dump on stderr)
    local d raw
    d=$(sysfs) || { echo "psn_drop -1"; echo "retrans -1"; return 1; }
    raw=$(sudo cat "$d/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g')
    echo "$raw" >&2
    echo "psn_drop $(echo "$raw" | sed -n 's/^ *PSN drop cnt: *//p' | head -1)"
    echo "retrans $(echo "$raw"  | sed -n 's/^ *Retrans cnt: *//p' | head -1)"
}

hugepages() {
    local want=$1 f=/sys/devices/system/node/node$NODE/hugepages/hugepages-2048kB
    local free; free=$(cat $f/free_hugepages)
    if [ "$free" -lt "$want" ]; then
        echo $(( $(cat $f/nr_hugepages) + want - free )) | sudo tee $f/nr_hugepages >/dev/null
        free=$(cat $f/free_hugepages)
    fi
    [ "$free" -ge "$want" ] || die "only $free free 2 MiB pages on node $NODE (need $want)"
    mount | grep -q ' /dev/hugepages type hugetlbfs' || die "/dev/hugepages is not a hugetlbfs mount"
    log "hugepages: $free free 2 MiB pages on node $NODE"
}

start() {   # start <name> <log> <cmd...>: run pinned to the node as root, record its pid
    local name=$1 logf=$2; shift 2
    ln -sfn "$(realpath -m "$logf")" "$RUN_DIR/$name.log"
    [ "${1#/}" = "$1" ] && set -- "$(command -v "$1")" "${@:2}"   # absolute path for sudo
    # sudo resets PATH: hand it the nix shell's numactl and the program by absolute path
    sudo bash -c 'echo $$ > "$1"; shift; exec "$@"' _ "$RUN_DIR/$name.pid" \
        "$(command -v numactl)" --cpunodebind="$NODE" --membind="$NODE" "$@" >"$logf" 2>&1 < /dev/null &
    sleep 1
    log "started $name (pid $(cat "$RUN_DIR/$name.pid" 2>/dev/null)): $*"
}

wait_for() {   # wait-for <name> <regex> <secs>
    local name=$1 re=$2 secs=$3 logf=$RUN_DIR/$1.log pid t=0
    pid=$(cat "$RUN_DIR/$name.pid" 2>/dev/null)
    while [ $t -lt "$secs" ]; do
        grep -qE "$re" "$logf" 2>/dev/null && return 0
        sudo kill -0 "$pid" 2>/dev/null || { log "$name exited"; return 1; }
        sleep 1; t=$((t + 1))
    done
    log "$name: '$re' not seen after $secs s"; return 1
}

stop() {
    local name=$1 pid
    pid=$(cat "$RUN_DIR/$name.pid" 2>/dev/null) || return 0
    if sudo kill -0 "$pid" 2>/dev/null; then
        sudo kill "$pid" 2>/dev/null; sleep 2
        sudo kill -0 "$pid" 2>/dev/null && sudo kill -9 "$pid" 2>/dev/null
        log "stopped $name (pid $pid)"
    fi
    sudo rm -f "$RUN_DIR/$name.pid"
}

# The paper's servers ran with CPU frequency boost disabled (clara and amy still do; rose has it
# enabled). "cpu-paper" saves the current boost setting and disables it; "cpu-restore" puts the
# saved setting back. The save file lives in /run (cleared at reboot).
CPU_SAVE=/run/jigsaw-ae.boost.saved
cpu_paper() {
    local b=/sys/devices/system/cpu/cpufreq/boost
    [ -e $b ] || { log "cpu: no boost control, leaving the CPU as is"; return 0; }
    [ -e $CPU_SAVE ] || cat $b | sudo tee $CPU_SAVE >/dev/null
    echo 0 | sudo tee $b >/dev/null
    log "cpu: boost $(cat $b) (saved: $(cat $CPU_SAVE))"
}
cpu_restore() {
    local b=/sys/devices/system/cpu/cpufreq/boost
    [ -e $CPU_SAVE ] || return 0
    sudo cat $CPU_SAVE | sudo tee $b >/dev/null
    sudo rm -f $CPU_SAVE
    log "cpu: boost restored to $(cat $b)"
}

info() {
    echo "node $HOST peer ${PEER:-none} numa $NODE vm_cpus $VM_CPUS proxy_cpu $PROXY_CPU bench_cpu $BENCH_CPU"
    echo "u280 $U280_BDF device $(cat /sys/bus/pci/devices/$U280_BDF/device 2>/dev/null) driver $(basename "$(readlink -f /sys/bus/pci/devices/$U280_BDF/driver 2>/dev/null)" 2>/dev/null)"
    echo "sysfs $(sysfs 2>/dev/null || echo none)"
}

cmd=${1:?usage: node.sh setup|teardown|nstats|hugepages|start|wait-for|stop|info}; shift
case $cmd in
    setup)     setup "$@" ;;
    teardown)  unload_driver ;;
    nstats)    nstats ;;
    hugepages) hugepages "$@" ;;
    start)     start "$@" ;;
    wait-for)  wait_for "$@" ;;
    stop)      stop "$@" ;;
    info)      info ;;
    cpu-paper)   cpu_paper ;;
    cpu-restore) cpu_restore ;;
    *) die "unknown command $cmd" ;;
esac
