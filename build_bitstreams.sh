#!/usr/bin/env bash
# Rebuild the Alveo U280 bitstreams from source. Optional: bitstreams/ holds the images the paper's
# experiments used, and the experiments program those.
#
#   ./build_bitstreams.sh [--install] [design...]
#     design     jigsaw_baseline jigsaw_baseline_rdma jigsaw_minus_nw jigsaw_host_controller
#                jigsaw_device_controller (default: all five)
#     --install  copy the new images into bitstreams/ (replacing the paper's) after they are built
#
# Needs ./fetch.sh --hw (Coyote's network stack), Vivado 2023.2 (the version the paper's images
# were built with) and a license for the U280. On the testbed Vivado comes from `xilinx-shell`;
# elsewhere set VIVADO_SETTINGS=/path/to/Vivado/2023.2/settings64.sh. Each design takes several
# hours and tens of GB of memory; outputs go to build/hw/<design>/bitstreams/cyt_top.bit.
#
# The hardware sources are those of the pinned Coyote commit; they are byte-identical to the
# sources the paper's images were built from. Rebuilt images are functionally the same but not
# bit-identical (Vivado embeds build timestamps and placement can differ).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")" && pwd)
COYOTE=$ROOT/src/Coyote
ALL="jigsaw_baseline jigsaw_baseline_rdma jigsaw_minus_nw jigsaw_host_controller jigsaw_device_controller"
INSTALL=0
[ "${1:-}" = --install ] && { INSTALL=1; shift; }
DESIGNS=${*:-$ALL}
[ -e "$COYOTE/hw/services/network/.git" ] || { echo "run ./fetch.sh --hw first (Coyote's network stack)"; exit 1; }

LICENSE=${LM_LICENSE_FILE:-/share/xilinx/Xilinx.lic}
CMAKE_BIN=$(nix-shell -p cmake --run 'dirname $(command -v cmake)' 2>/dev/null | tail -1)
ENV="export LM_LICENSE_FILE=$LICENSE; export TERM=\${TERM:-xterm}; export PATH=$CMAKE_BIN:\$PATH;"
if [ -n "${VIVADO_SETTINGS:-}" ]; then
    run_vivado() { bash -c "source $VIVADO_SETTINGS >/dev/null; $ENV $1"; }
elif command -v xilinx-shell >/dev/null; then
    run_vivado() { xilinx-shell -c "$ENV $1"; }
else
    echo "no Vivado: set VIVADO_SETTINGS=/path/to/Vivado/2023.2/settings64.sh"; exit 1
fi
GOT=$(run_vivado "vivado -version | head -1" 2>/dev/null | grep -o 'v20[0-9.]*' | head -1)
[ "$GOT" = v2023.2 ] || echo "warning: Vivado $GOT, the paper's images were built with v2023.2"

for d in $DESIGNS; do
    b=$ROOT/build/hw/$d
    echo "[$(date +%T)] $d: building in $b (log: $b.log)"
    mkdir -p "$b"
    run_vivado "cd $b && cmake $COYOTE/examples/$d/hw -DFDEV_NAME=u280 -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
                && make project && make bitgen" >"$b.log" 2>&1 \
        || { tail -20 "$b.log"; echo "$d: build failed ($b.log)"; exit 1; }
    [ -f "$b/bitstreams/cyt_top.bit" ] || { echo "$d: no bitstream produced ($b.log)"; exit 1; }
    echo "[$(date +%T)] $d: $b/bitstreams/cyt_top.bit"
    if [ $INSTALL = 1 ]; then
        cp "$b/bitstreams/cyt_top.bit" "$ROOT/bitstreams/$d/cyt_top.bit"
        echo "  installed into bitstreams/$d/"
    fi
done
