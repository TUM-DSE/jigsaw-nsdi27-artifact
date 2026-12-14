#!/usr/bin/env bash
# Figure 10 (simulation, CPU only): DMA completion time (DCT) slowdown under congestion on the
# k=4 fat-tree: WebSearch background load 30-90% (3 seeds), periodic incast, saturating incast.
# Paper: mmio median <= 1.18x at 90% load (p99 <= 8.4x); 1 MiB median up to 1.98x, p99 up to
# 21x; periodic incast median 1.00 for every class; saturating storm max stall 28.5 ms; every
# operation completes in order.
# Runs on any x86_64 Linux machine with Nix; the 15 scenarios run in parallel (~1 h on 48 cores).
# Output: <sim>/experiments/fig_dct.pdf, numbers from analyze_dct.py.
#   fig10.sh [--plot-only]
source "$(dirname "$0")/lib/env.sh"
set -eu
cd "$SIM"
if [ "${1:-}" != --plot-only ]; then
    [ -x simulation/build/scratch/jigsaw ] || nix-shell shell.nix --run "cd simulation && python2 ./waf configure && python2 ./waf build -j$(nproc)"
    nix-shell shell.nix --run "PARALLEL=1 experiments/run_dct.sh"
fi
nix-shell "$ROOT/shell.nix" --run "python3 experiments/analyze_dct.py && python3 experiments/plot_dct.py"
log "figure: $SIM/experiments/fig_dct.pdf"
