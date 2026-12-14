#!/usr/bin/env bash
# Figure 9 (simulation, CPU only): end-to-end time of the application traces on an idle k=4
# fat-tree (3-tier, cross-pod) vs a single switch.
# Paper: geomean 1.042x (4.2%), compute-heavy apps 1.00x, bfs worst at 1.22x.
# Runs on any x86_64 Linux machine with Nix; ~15 min on 48 cores.
# Output: <sim>/experiments/fig_a2_topology.pdf, numbers from analyze_a2.py.
#   fig09.sh [--plot-only]
source "$(dirname "$0")/lib/env.sh"
set -eu
cd "$SIM"
if [ "${1:-}" != --plot-only ]; then
    [ -x simulation/build/scratch/jigsaw ] || nix-shell shell.nix --run "cd simulation && python2 ./waf configure && python2 ./waf build -j$(nproc)"
    nix-shell shell.nix --run "experiments/run_a2.sh && experiments/run_apps.sh idle"
fi
nix-shell "$ROOT/shell.nix" --run "python3 experiments/analyze_a2.py && python3 experiments/plot_a2.py"
log "figure: $SIM/experiments/fig_a2_topology.pdf"
