#!/usr/bin/env bash
# Figure 1(b,c): DMA throughput and latency, Jigsaw vs a CPU-mediated remote accelerator.
# Paper: at 1 MiB, 2.7x the throughput and 63% lower latency in both directions.
# Testbed time: ~5 min. Output: <out>/jigsaw-motivation.pdf (panel (a), GPU stranding, is
# drawn from the shipped trace-analysis data and is not re-run).
source "$(dirname "$0")/lib/figure.sh"
arm vm-jigsaw
arm cpu-attached
plot_testbed "Fig 1"
log "figure: $OUT/jigsaw-motivation.pdf"
