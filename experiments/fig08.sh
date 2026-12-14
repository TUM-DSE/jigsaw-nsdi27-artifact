#!/usr/bin/env bash
# Figure 8: ablation of Jigsaw's DMA overheads: (a) protocol (no network, no VM), (b) network
# (no VM), (c) virtualization, (d) 4 KiB latency decomposition.
# Paper: throughput reductions 32.8% / 52.2% / 63.4% (Baseline) / 28.5% (Jigsaw);
# 4 KiB H2D: setup is 45.6% of 40.6 us.
# Testbed time: ~12 min. Output: <out>/ablation-study.pdf
source "$(dirname "$0")/lib/figure.sh"
arm bm-baseline
arm bm-minus-nw
arm bm-jigsaw
arm vm-baseline
arm vm-minus-nw
arm vm-jigsaw
plot_testbed "Fig 8"
log "figure: $OUT/ablation-study.pdf"
