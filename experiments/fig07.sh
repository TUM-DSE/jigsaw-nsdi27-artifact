#!/usr/bin/env bash
# Figure 7: microbenchmarks in a VM, Baseline vs Jigsaw: (a) MMIO latency, (b) DMA throughput,
# (c) runtime vs device compute time.
# Paper: MMIO read 2.0x / write 1.08x; DMA 78.8% (H2D) / 77.3% (D2H) of Baseline at 1 MiB;
# runtime ratio 1.68x at 400 ns compute -> 1.01x at 4 ms.
# Testbed time: ~4 min. Output: <out>/eval-microbench.pdf
source "$(dirname "$0")/lib/figure.sh"
arm vm-baseline
arm vm-jigsaw
plot_testbed "Fig 7"
log "figure: $OUT/eval-microbench.pdf"
