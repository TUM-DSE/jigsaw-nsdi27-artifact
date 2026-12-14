# Common environment for the Jigsaw artifact scripts. Sourced, not executed.
#
# The scripts run on one of the two testbed nodes (amy or rose) and drive the
# other node over ssh. Both nodes must see this repository at the same path
# (the testbed's /home is shared over NFS).

# (no pipefail: several checks pipe into "grep -q", which closes the pipe early)

AE_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)   # experiments/
ROOT=$(cd "$AE_DIR/.." && pwd)
COYOTE=$ROOT/src/Coyote
LINUX=$ROOT/src/spdm-linux
QEMU_SRC=$ROOT/src/qemu
SIM=$ROOT/src/jigsaw-ns3-sim
BITSTREAMS=$ROOT/bitstreams
ANALYSIS=$ROOT/analysis
GUEST=$ROOT/build/guest      # guest kernel, benchmark module and VM image (shared by both nodes)
HOST=$(hostname -s)

# Per-node build directories: /nix/store is local to each node, so binaries
# are built on the node that runs them.
BUILD=$ROOT/build/$HOST

# ---------------------------------------------------------------- testbed --
# FPGA network identity of each node's Alveo U280 (driver parameters).
declare -A FPGA_IP=(  [amy]=0a000001     [clara]=0a000002     [rose]=0a000003 )
declare -A FPGA_MAC=( [amy]=000A350E24D6 [clara]=000A350E24F2 [rose]=000A350E24E6 )
# The other node of the pair; override with JIGSAW_PEER.
declare -A DEFAULT_PEER=( [amy]=rose [rose]=amy [clara]=amy )

PEER=${JIGSAW_PEER:-${DEFAULT_PEER[$HOST]:-}}
# PCIe address of the U280 and its root port (both testbed nodes: e1:00.0 under e0:03.1).
U280_BDF=${JIGSAW_U280_BDF:-0000:e1:00.0}
U280_PORT=${JIGSAW_U280_PORT:-0000:e0:03.1}

# Management (out-of-band) IPv4 address of a node, used for the RDMA queue-pair exchange.
oob_ip() { getent ahostsv4 "$1" | awk 'NR==1 {print $1}'; }

# NUMA node of the U280 and the CPUs of that node (first hardware thread of each core only).
# (falls back to node 1, the U280's node on both testbed servers, when the card is off the bus;
#  node.sh setup then stops with an explanation)
u280_node() { local n; n=$(cat /sys/bus/pci/devices/$U280_PORT/numa_node 2>/dev/null); [ "${n:--1}" -ge 0 ] && echo "$n" || echo 1; }
node_cores() {
    local node=$1 c
    for c in $(ls -d /sys/devices/system/node/node$node/cpu[0-9]* | sed 's|.*/cpu||' | sort -n); do
        # keep a CPU only if it is the first thread of its core
        [ "$(cut -d, -f1 /sys/devices/system/cpu/cpu$c/topology/thread_siblings_list | cut -d- -f1)" = "$c" ] && echo "$c"
    done
}
NODE=${JIGSAW_NODE:-$(u280_node)}
CORES=($(node_cores "$NODE"))
# The VM gets the last 8 cores of the U280's node, the forwarding/proxy process the core before them,
# everything else (device-side programs, benchmarks without a VM) the core before that.
VM_CPUS=$(IFS=,; echo "${CORES[*]: -8}")
PROXY_CPU=${CORES[-9]}
BENCH_CPU=${CORES[-10]}

# Pin a command to the U280's node: CPU and memory.
pinned() { numactl --cpunodebind="$NODE" --membind="$NODE" "$@"; }

# ---------------------------------------------------------------- helpers --
log()  { echo "[$(date +%T) $HOST] $*" >&2; }
die()  { log "ERROR: $*"; exit 1; }

# Run a command on the peer node, in this repository (node.sh enters the nix shell itself).
on_peer() {
    [ -n "$PEER" ] || die "no peer node: set JIGSAW_PEER"
    ssh -o BatchMode=yes -o ConnectTimeout=15 "$PEER" "cd '$ROOT' && $*"
}

# Re-execute the calling script inside the pinned nix shell unless already in it.
in_nix_shell() {
    if [ -z "${JIGSAW_IN_SHELL:-}" ]; then
        export JIGSAW_IN_SHELL=1
        exec nix-shell "$ROOT/shell.nix" --run "$(printf '%q ' "$0" "$@")"
    fi
}
