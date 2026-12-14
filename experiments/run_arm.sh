#!/usr/bin/env bash
# Run one system configuration ("arm") of the testbed experiments and write its log
# under the name the plotting scripts expect.
#
#   experiments/run_arm.sh <arm> [--cycles-scale N] [--out DIR] [--tries N] [--skip-existing]
#
# Run it on amy or rose; the other node is the peer (JIGSAW_PEER overrides).
# THIS node is the host server (runs the VM); the PEER is the device server.
#
# arms (paper log name in parentheses):
#   vm-baseline   locally attached device, VM                  (jigsaw-baseline.log)
#   vm-minus-nw   Jigsaw protocol without the network, VM      (jigsaw-minus-nw.log)
#   vm-jigsaw     Jigsaw, host + device controller, VM         (jigsaw-nw-attached.log)
#   vm-vfio-fwd   software forwarder (vfio-fwd), VM            (jigsaw-sw-forwarder.log)
#   bm-baseline   locally attached device, no VM               (no-virt-jigsaw-baseline.log)
#   bm-minus-nw   Jigsaw protocol without the network, no VM   (no-virt-jigsaw-minus-nw.log)
#   bm-jigsaw     Jigsaw, host + device controller, no VM      (no-virt-jigsaw-nw-attached.log)
#   cpu-attached  CPU-mediated remote accelerator              (cpu-attached-remote.log)
# With --cycles-scale N (N > 1) the VM arms write <name>-csN.log.
#
# Every attempt starts from freshly programmed FPGAs. An attempt fails if a program
# does not come up, the run does not finish within its timeout, or (network arms)
# either U280 reports RoCE retransmissions or PSN drops: the Coyote RoCE stack of this
# prototype can lock up after retransmissions. A failed attempt is retried (default 5 tries).
source "$(dirname "$0")/lib/env.sh"
in_nix_shell "$@"
set -u

ARM=${1:?usage: run_arm.sh <arm> [--cycles-scale N] [--out DIR] [--tries N]}; shift
CS=1; OUT=$ROOT/results/$(date +%Y%m%d); TRIES=5; SKIP=0
while [ $# -gt 0 ]; do
    case $1 in
        --cycles-scale) CS=$2; shift 2 ;;
        --out)          OUT=$2; shift 2 ;;
        --tries)        TRIES=$2; shift 2 ;;
        --skip-existing) SKIP=1; shift ;;
        *) die "unknown option $1" ;;
    esac
done
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)

SW=$BUILD/sw
PSW=$ROOT/build/$PEER/sw
PEER_OOB=$(oob_ip "$PEER")
QEMU=$BUILD/qemu/qemu-system-x86_64
suffix=$([ "$CS" -gt 1 ] && echo "-cs$CS" || true)

# ------------------------------------------------------------ arm table --
# HERE_DESIGN / PEER_DESIGN: bitstreams; PEER_PROG + PEER_READY: device-side program and the
# line it prints when it is ready; HOST_PROG + HOST_READY: host-side program (VM arms) and its
# ready line ("" = none, just check it is alive); BENCH: the benchmark (no-VM arms);
# KIND: vm | bm; NAME: log file name.
PEER_DESIGN=""; PEER_PROG=""; PEER_READY=""; HOST_PROG=""; HOST_READY=""; BENCH=""
case $ARM in
vm-baseline)
    KIND=vm; NAME=jigsaw-baseline$suffix; HERE_DESIGN=jigsaw_baseline
    HOST_PROG="$SW/jigsaw_baseline/sw/test" ;;
vm-minus-nw)
    KIND=vm; NAME=jigsaw-minus-nw$suffix; HERE_DESIGN=jigsaw_minus_nw
    HOST_PROG="$SW/jigsaw_minus_nw/sw/test" ;;
vm-jigsaw)
    KIND=vm; NAME=jigsaw-nw-attached$suffix; HERE_DESIGN=jigsaw_host_controller; PEER_DESIGN=jigsaw_device_controller
    PEER_PROG="$PSW/jigsaw_device_controller/sw/test"; PEER_READY="Waiting for host connection"
    HOST_PROG="$SW/jigsaw_host_controller/sw/test -i $PEER_OOB"; HOST_READY="RDMA connection established" ;;
vm-vfio-fwd)
    KIND=vm; NAME=jigsaw-sw-forwarder$suffix; HERE_DESIGN=jigsaw_baseline_rdma; PEER_DESIGN=jigsaw_baseline_rdma
    PEER_PROG="$PSW/jigsaw_sw_forwarder/sw_device/test"; PEER_READY="Waiting for host connection"
    HOST_PROG="$SW/jigsaw_sw_forwarder/sw_host/test -i $PEER_OOB"; HOST_READY="SHMEM application started" ;;
bm-baseline)
    KIND=bm; NAME=no-virt-jigsaw-baseline; HERE_DESIGN=jigsaw_baseline
    BENCH="$SW/jigsaw_baseline/sw_no_vm/test" ;;
bm-minus-nw)
    KIND=bm; NAME=no-virt-jigsaw-minus-nw; HERE_DESIGN=jigsaw_minus_nw
    BENCH="$SW/jigsaw_minus_nw/sw_no_vm/test" ;;
bm-jigsaw)
    KIND=bm; NAME=no-virt-jigsaw-nw-attached; HERE_DESIGN=jigsaw_host_controller; PEER_DESIGN=jigsaw_device_controller
    PEER_PROG="$PSW/jigsaw_device_controller/sw/test"; PEER_READY="Waiting for host connection"
    BENCH="$SW/jigsaw_host_controller/sw_no_vm/test -i $PEER_OOB" ;;
cpu-attached)
    KIND=bm; NAME=cpu-attached-remote; HERE_DESIGN=jigsaw_baseline_rdma; PEER_DESIGN=jigsaw_baseline_rdma
    # the server prints "Server ready" only after the client has connected (initRDMA blocks)
    PEER_PROG="$PSW/jigsaw_baseline_rdma/sw_server_coyote_api/test"; PEER_READY="Starting Combined"
    BENCH="$SW/jigsaw_baseline_rdma/sw_client_coyote_api/test -i $PEER_OOB -n 10" ;;
*) die "unknown arm $ARM" ;;
esac
[ "$KIND" = vm ] || [ "$CS" -eq 1 ] || die "--cycles-scale applies to the VM arms only"
NETWORK=$([ -n "$PEER_DESIGN" ] && echo 1 || echo 0)
if [ "$SKIP" = 1 ] && [ -s "$OUT/$NAME.log" ]; then log "$ARM: $OUT/$NAME.log exists, skipping"; exit 0; fi

# -------------------------------------------------------------- helpers --
node()      { "$AE_DIR/node.sh" "$@"; }
peer_node() { on_peer "experiments/node.sh $*"; }

cleanup() {
    node cpu-restore 2>/dev/null
    [ "$NETWORK" = 1 ] && peer_node cpu-restore 2>/dev/null
    node stop host 2>/dev/null
    [ "$NETWORK" = 1 ] && peer_node stop device 2>/dev/null
    [ -n "${VMPID:-}" ] && kill "$VMPID" 2>/dev/null
    sudo pkill -f "^$(command -v numactl) .*$QEMU" 2>/dev/null; sudo pkill -x -f "$QEMU .*" 2>/dev/null
    return 0
}
trap cleanup EXIT

counters_clean() {   # both U280s: no retransmissions, no PSN drops
    local f=$1 bad=0 n
    { echo "== $HOST"; node nstats; } >"$f" 2>&1
    [ "$NETWORK" = 1 ] && { echo "== $PEER"; peer_node nstats; } >>"$f" 2>&1
    for n in $(awk '$1=="psn_drop"||$1=="retrans" {print $2}' "$f"); do [ "$n" = 0 ] || bad=1; done
    [ $bad = 0 ]
}

attempt() {   # one try; returns 0 on a clean, complete run
    local a=$1 dir=$OUT/attempts/$NAME.$a
    mkdir -p "$dir"
    log "== $ARM attempt $a/$TRIES -> $dir"
    node setup "$HERE_DESIGN" 2>>"$dir/setup.log" || return 1
    node hugepages 8192 2>>"$dir/setup.log" || return 1
    if [ "$NETWORK" = 1 ]; then
        peer_node setup "$PEER_DESIGN" 2>>"$dir/setup.log" || return 1
        peer_node hugepages 8192 2>>"$dir/setup.log" || return 1
        peer_node start device "$dir/device.log" taskset -c "$BENCH_CPU" $PEER_PROG
        peer_node wait-for device "\"$PEER_READY\"" 60 || return 1
        sleep 2   # let the device program reach its listening socket
    fi
    if [ "$KIND" = vm ]; then
        sudo rm -f /dev/hugepages/ivshmem
        node start host "$dir/host.log" taskset -c "$PROXY_CPU" $HOST_PROG
        if [ -n "$HOST_READY" ]; then node wait-for host "$HOST_READY" 60 || return 1; else sleep 5; fi
        # the VM, pinned to the U280's node (cores and memory), as in the paper's setup
        # (as root, like the host-side program that creates the shared-memory file)
        local qemu_cmd=(sudo "$(command -v numactl)" --cpunodebind="$NODE" --membind="$NODE" "$(command -v taskset)" -c "$VM_CPUS" "$QEMU"
            -m 8G -object memory-backend-memfd,id=sysmem-file,size=8G,host-nodes=$NODE,policy=bind,hugetlb=on,hugetlbsize=2M
            -numa node,memdev=sysmem-file -smp 8 -kernel "$GUEST/bzImage"
            -append "console=ttyS0 root=/dev/sda rw earlyprintk=serial net.ifnames=0 nokaslr swiotlb=noforce iommu=off log_buf_len=16M"
            -drive file="$GUEST/rootfs.img",format=raw,snapshot=on
            -object memory-backend-file,size=16M,share=on,mem-path=/dev/hugepages/ivshmem,id=hostmem,host-nodes=$NODE,policy=bind,prealloc=on
            -device ivshmem-plain,memdev=hostmem -enable-kvm -nographic -cpu EPYC-v4,+vpclmulqdq,+invtsc -no-reboot
            -machine q35,accel=kvm,kernel_irqchip=on -device disagg-fake-pci,bar-size=2097152)
        expect "$AE_DIR/lib/vm.exp" "$CS" 600 "${qemu_cmd[@]}" >"$dir/$NAME.log" 2>&1 &
        VMPID=$!
        wait $VMPID; local rc=$?; VMPID=""
        log "VM exited with $rc"
        [ $rc = 0 ] || return 1
        grep -q 'TRACE_CSV: all trace sets complete' "$dir/$NAME.log" || return 1
    else
        log "benchmark: $BENCH"
        sudo timeout 1200 "$(command -v numactl)" --cpunodebind="$NODE" --membind="$NODE" \
            "$(command -v taskset)" -c "$BENCH_CPU" $BENCH >"$dir/$NAME.log" 2>&1 < /dev/null
        local rc=$?; log "benchmark exited with $rc"
        [ $rc = 0 ] || return 1
    fi
    if [ "$NETWORK" = 1 ]; then
        counters_clean "$dir/nstats.log" || { log "RoCE retransmissions or PSN drops (see $dir/nstats.log)"; return 1; }
    fi
    cp "$dir/$NAME.log" "$OUT/$NAME.log"
    return 0
}

log "arm $ARM: host $HOST, device ${PEER_DESIGN:+$PEER}, NUMA node $NODE, cycles_scale $CS, out $OUT"
# the paper's CPU configuration (frequency boost off) on every node involved, restored on exit
node cpu-paper || die "cannot set the CPU configuration"
[ "$NETWORK" = 1 ] && { peer_node cpu-paper || die "cannot set the CPU configuration on $PEER"; }
for a in $(seq 1 "$TRIES"); do
    if attempt "$a"; then
        cleanup
        log "== $ARM OK after $a attempt(s): $OUT/$NAME.log"
        exit 0
    fi
    log "== $ARM attempt $a failed"
    cleanup
done
die "$ARM failed $TRIES times"
