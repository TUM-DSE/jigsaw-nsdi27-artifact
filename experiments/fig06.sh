#!/usr/bin/env bash
# Figure 6: end-to-end time of the 19 Vortex application traces (long set), compute replayed at
# the Vortex ASIC clock (cycles_scale=6), for Baseline, Jigsaw and vfio-fwd, all in a VM.
# Paper: Jigsaw 9.9% geomean slowdown (worst bfs 46%); vfio-fwd 24.5%, ~2.5x Jigsaw's overhead.
# Testbed time: ~6 min. Output: <out>/E2E_App_Performance-long-cs6.pdf
source "$(dirname "$0")/lib/figure.sh"
arm vm-baseline --cycles-scale 6
arm vm-jigsaw   --cycles-scale 6
arm vm-vfio-fwd --cycles-scale 6
plot_testbed "Fig 6"
log "figure: $OUT/E2E_App_Performance-long-cs6.pdf"
