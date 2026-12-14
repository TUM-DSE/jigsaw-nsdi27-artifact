# Jigsaw — NSDI'27 Artifact

This repository reproduces the evaluation of *Jigsaw* (NSDI'27). It contains scripts, the
prebuilt FPGA bitstreams and the paper's raw logs; `fetch.sh` fetches every source component at
the exact commit used for the paper and `setup.sh` builds everything from source, including the
guest VM image. Every figure and table of the evaluation has one script.

| Paper | What | Script | Where | Time |
|---|---|---|---|---|
| Fig. 1(b,c) | DMA throughput/latency: Jigsaw vs CPU-mediated forwarding | `experiments/fig01bc.sh` | testbed | ~6 min |
| Fig. 6 | End-to-end time of 19 Vortex application traces: Baseline, Jigsaw, vfio-fwd | `experiments/fig06.sh` | testbed | ~8 min |
| Fig. 7 | Microbenchmarks: MMIO latency, DMA throughput, compute vs data | `experiments/fig07.sh` | testbed | ~5 min |
| Fig. 8 | Ablation: protocol, network, virtualization; 4 KiB latency decomposition | `experiments/fig08.sh` | testbed | ~11 min |
| Fig. 9 | Fat-tree vs single-switch application time (ns-3) | `experiments/fig09.sh` | any x86-64 Linux + Nix | ~2 min |
| Fig. 10 | DMA completion time under congestion and incast (ns-3) | `experiments/fig10.sh` | any x86-64 Linux + Nix | ~1 h (48 cores) |
| Table 4 | FPGA resource utilization | `analysis/tab04.py` | anywhere | seconds |
| Figs. 1(b,c), 6, 7, 8 | all testbed experiments | `experiments/run_all.sh` | testbed | ~23 min |

Figure 1(a) (GPU stranding in the Alibaba trace) is plotted from the shipped analysis output and is
not re-run. Figures 2–5 are diagrams; Tables 1–3 and 5 are not experiments.

Every testbed script ends by printing the numbers the paper quotes next to the same numbers
computed from the paper's own logs (`data/paper_logs/`) and from the new run
(`analysis/compare.py`).

## Repository layout

```
fetch.sh               fetch the sources (pinned commits) into src/
setup.sh               build everything on both nodes into build/
build_bitstreams.sh    optional: rebuild the FPGA bitstreams from source (Vivado 2023.2)
shell.nix              pinned build/analysis environment (nixpkgs 26.05); all scripts run inside it
bitstreams/            the paper's U280 bitstreams (MD5SUMS)
experiments/           one script per figure, run_all.sh, run_arm.sh (one system configuration),
                       node.sh (per-node FPGA/driver/program control)
analysis/              plot_benchmarks.py (all testbed figures), compare.py, tab04.py
data/paper_logs/       the raw logs behind the paper's testbed figures
data/utilization/      Vivado utilization reports behind Table 4
```

Sources (`./fetch.sh`, into `src/`):

| component | repository | commit | what |
|---|---|---|---|
| Coyote | github.com/harshanavkis/Coyote | `9533c087` (branch `jigsaw-nsdi27-ae`) | FPGA shell, Jigsaw host/device controllers, all host/device programs, driver |
| spdm-linux | github.com/harshanavkis/spdm-linux | `63c92832` | guest kernel (Jigsaw guest changes) and the guest benchmark module |
| qemu | github.com/harshanavkis/jigsaw-nsdi27-qemu (mirror of maxjae/qemu) | `9b855bf9` (branch `disagg-fake-device`) | QEMU with the trapped guest device |
| jigsaw-ns3-sim | github.com/harshanavkis/High-Precision-Congestion-Control | `b12fdb8` (branch `nsdi27-ae`) | HPCC ns-3 simulator with Jigsaw's request-response replay |
| network stack | github.com/fpgasystems/fpga-network-stack | `9eda6ce9` | Coyote's RoCE stack (`./fetch.sh --hw`, bitstream builds only) |

Coyote `9533c087` is the commit the paper's experiments ran (`8d12dd29`) plus two build fixes for
newer host kernels (Linux >= 6.13) and a rename of the driver to `jigsaw_coyote` (module, PCI
driver, `/dev/jigsaw_fpga_*`, `/sys/kernel/jigsaw_sysfs_*`), so that it coexists with other users'
Coyote drivers for the nodes' other FPGAs. None of them changes the driver's behaviour.

## Testbed

Two servers, **amy** and **rose**: AMD EPYC 7413 (24 cores), Linux 6.18, each with an AMD Alveo
U280 FPGA, connected through a 100 Gbps switch. The node you run a script on is the *host server*
(it runs the VM and the host side of each system); the other node is the *device server*. The
scripts drive the device server over ssh, so you only ever log into one node. We recommend amy as
the host server (see *Expected results*).

Requirements, all met on amy and rose:
- `/home` is shared between the two nodes (NFS): the repository is at the same path on both;
- passwordless `sudo` (programming the FPGA, loading the driver, hugepages, QEMU with KVM, building
  the guest image);
- passwordless ssh from each node to the other (`ssh rose` on amy and `ssh amy` on rose must work);
- Nix; Vivado's hardware manager for JTAG programming (`xilinx-shell` on the testbed).

**Exclusive use.** The experiments reprogram both FPGAs and measure latencies: one reviewer at a
time. Please book a slot (see HotCRP) and do not run anything else on amy or rose during it.

## Getting started (~30 minutes)

```bash
ssh amy
git clone https://github.com/TUM-DSE/jigsaw-nsdi27-artifact.git && cd jigsaw-nsdi27-artifact
./fetch.sh                  # ~3 min
./setup.sh                  # ~15 min: builds on amy and (in parallel) on rose
experiments/fig07.sh        # ~5 min: Figure 7
```

`fig07.sh` ends with a comparison table and writes `results/latest/eval-microbench.pdf`.

## Detailed instructions

Each `experiments/figNN.sh` runs the system configurations ("arms") its figure needs unless their
logs are already in the results directory (`results/latest`, or `--out DIR`), then plots the
figure into that directory and prints the comparison. Figures share arms (e.g. Figures 7 and 8 both
use the VM runs of Baseline and Jigsaw), so running them one after another does not repeat work.
`experiments/run_all.sh` runs everything once into a fresh directory.

Options: `--out DIR` (results directory), `--plot-only` (only plot what is in DIR), `--paper` (plot
the paper's logs from `data/paper_logs/`).

### The arms

`experiments/run_arm.sh <arm>` runs one configuration and writes its log under the name the
plotting script expects (the paper's logs in `data/paper_logs/` have the same names):

| arm | system | bitstreams (host / device server) | log |
|---|---|---|---|
| `vm-baseline` | accelerator attached locally, used from a VM | `jigsaw_baseline` / – | `jigsaw-baseline.log` |
| `vm-minus-nw` | Jigsaw protocol without the network, VM | `jigsaw_minus_nw` / – | `jigsaw-minus-nw.log` |
| `vm-jigsaw` | Jigsaw host + device controller, VM | `jigsaw_host_controller` / `jigsaw_device_controller` | `jigsaw-nw-attached.log` |
| `vm-vfio-fwd` | software forwarder (vfio-user style), VM | `jigsaw_baseline_rdma` / `jigsaw_baseline_rdma` | `jigsaw-sw-forwarder.log` |
| `bm-baseline` | accelerator attached locally, no VM | `jigsaw_baseline` / – | `no-virt-jigsaw-baseline.log` |
| `bm-minus-nw` | Jigsaw protocol without the network, no VM | `jigsaw_minus_nw` / – | `no-virt-jigsaw-minus-nw.log` |
| `bm-jigsaw` | Jigsaw, no VM | `jigsaw_host_controller` / `jigsaw_device_controller` | `no-virt-jigsaw-nw-attached.log` |
| `cpu-attached` | CPU-mediated remote accelerator | `jigsaw_baseline_rdma` / `jigsaw_baseline_rdma` | `cpu-attached-remote.log` |

`--cycles-scale 6` (VM arms, Figure 6) replays the application traces' compute at the Vortex ASIC
clock and writes `<log>-cs6.log`.

In the VM arms the guest module `my_qemu_edu.ko` runs the whole benchmark battery when it is loaded
(MMIO and DMA microbenchmarks, the compute sweep, then the application traces) and prints the
results to the kernel log. The script boots the guest, loads the module on the serial console and
waits for `TRACE_CSV: all trace sets complete`.

Every run pins the VM, the host-side process and the benchmarks to the U280's NUMA node (cores and
memory), uses 2 MiB hugepages on that node, and disables CPU frequency boost on both nodes for its
duration (as on the paper's servers; the previous setting is restored afterwards).

### Failures and retries

Each attempt starts from freshly programmed FPGAs on both nodes. An attempt fails if a program does
not come up, the run does not finish within its timeout, or (network arms) either FPGA's RoCE
counters show retransmissions or PSN drops: the prototype's RoCE stack can lock up after
retransmissions, and only reprogramming clears that state. Failed attempts are retried (5 tries by
default, `--tries N`); every attempt's logs, including the RoCE counters, stay in
`<out>/attempts/<log>.<n>/`.

### Simulation (Figures 9 and 10)

`src/jigsaw-ns3-sim` is the HPCC ns-3 simulator with Jigsaw's request-response replay (see its
`README.jigsaw.md`). `experiments/fig09.sh` and `fig10.sh` build it (gcc 5 / python 2 from a pinned
nixpkgs, its own `shell.nix`), run the scenarios (Figure 10: 15 scenarios in parallel) and plot.
The simulator is deterministic: the numbers match the paper exactly.

### Rebuilding the bitstreams (optional)

`./fetch.sh --hw && ./build_bitstreams.sh [--install] [design...]` rebuilds the five U280 images
with Vivado 2023.2 from the pinned Coyote sources (byte-identical to those the paper's images were
built from). Several hours per design; not needed for the evaluation.

## Troubleshooting

- **"the U280's root port ... is missing"**: the card did not link when the node booted. Program it
  over JTAG (`experiments/node.sh setup jigsaw_baseline` does this before failing), then warm-reboot
  the node; the programmed image survives the reboot and the card links. Contact us if you cannot
  reboot.
- The nodes also hold a Versal V80 that other people use, possibly with a stock Coyote driver.
  Ours is named `jigsaw_coyote` and binds only the U280; the scripts never unload another driver
  (if another driver claims the U280 after reprogramming, only the U280 is detached from it).
- **A run fails repeatedly** (`attempts/<log>.<n>/` shows a timeout or nonzero RoCE counters):
  rerun the figure script; finished configurations are kept. If both FPGAs stop answering, see the
  first point.

## Expected results

Two full runs (amy host, rose device) against the paper:

| claim | paper | run 1 | run 2 |
|---|---|---|---|
| Fig 6: Jigsaw slowdown, geomean | 9.9% | 9.9% | 10.6% |
| Fig 6: vfio-fwd slowdown, geomean | 24.5% | 23.6% | 23.7% |
| Fig 6: vfio-fwd overhead / Jigsaw overhead | 2.5x | 2.4x | 2.2x |
| Fig 1: throughput vs CPU-attached, 1 MiB H2D / D2H | 2.7x / 2.7x | 2.43x / 2.70x | 2.39x / 2.74x |
| Fig 7(a): MMIO read / write latency vs Baseline | 2.0x / 1.08x | 2.18x / 0.87x | 2.25x / 0.90x |
| Fig 7(b): DMA throughput vs Baseline, 1 MiB H2D / D2H | 78.8% / 77.3% | 79.4% / 69.8% | 75.7% / 73.4% |
| Fig 7(c): runtime vs Baseline at 400 ns / 4 ms compute | 1.68x / 1.01x | 1.83x / 1.01x | 1.85x / 1.01x |
| Fig 8: protocol / network / virt. (Baseline) / virt. (Jigsaw) | 32.8 / 52.2 / 63.4 / 28.5% | 27.4 / 51.7 / 57.7 / 34.5% | 24.4 / 52.4 / 56.2 / 34.9% |
| Fig 8(d): 4 KiB setup share of total latency | 45.6% of 40.6 us | 47.5% of 42.8 us | 48.7% of 43.6 us |
| Fig 9, Fig 10, Table 4 | | identical | identical |

Jigsaw's own measurements (DMA throughput, MMIO latency, application times) match the paper's
within a few percent. The ratios that move are those against the locally attached Baseline: the
paper's host server was a third machine (clara, same CPU and FPGA, no longer available), and on amy
the local Baseline is faster for D2H DMA (10.9 vs 9.6 GiB/s at 1 MiB) and slower for small MMIO
writes (9.0 vs 6.5 us at 1 B). With rose as the host server the Baseline is faster still, so amy is
the closer match. The conclusions hold in every run: Jigsaw's end-to-end overhead is ~10%,
vfio-fwd's is 2.2–2.5x larger, Jigsaw moves data 2.4–2.7x faster than CPU-mediated forwarding, and
its relative overhead falls to ~1.0x as compute grows.

## What differs from the paper's setup

- Host server amy instead of clara (see above); host kernel Linux 6.18 instead of 6.9.
- The guest image is built from scratch by `setup.sh` (Debian 13, as the paper's image) with a root
  auto-login on the serial console; the paper's runs logged in by hand.
- QEMU, the guest kernel (GCC 14, as in the paper) and all tools are built from source in the
  pinned Nix shell.
