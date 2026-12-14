# Jigsaw — NSDI'27 Artifact

Scripts to reproduce the evaluation of *Jigsaw* (NSDI'27).

## Requirements

Our two-node testbed, **amy** and **rose** (AMD EPYC 7413, Alveo U280 each, 100 Gbps switch); we give
reviewers access. Log into either node: it acts as the host server, the other one as the device
server. You need passwordless `sudo` and `ssh` between the two nodes (`ssh rose` from amy and
`ssh amy` from rose). Please use the testbed exclusively during your booked slot.

## Clone and set up (~25 min)

```bash
ssh amy
git clone https://github.com/TUM-DSE/jigsaw-nsdi27-artifact.git
cd jigsaw-nsdi27-artifact
./fetch.sh      # sources at the paper's commits, into src/
./setup.sh      # builds driver, host/device programs, QEMU, guest kernel and VM image on both nodes
```

## Run

Each script runs the experiments of one figure, plots it into `results/latest/` and prints the
numbers the paper reports next to the new ones.

| Paper | Command | Time |
|---|---|---|
| Fig. 1(b,c) | `experiments/fig01bc.sh` | ~6 min |
| Fig. 6 | `experiments/fig06.sh` | ~8 min |
| Fig. 7 | `experiments/fig07.sh` | ~5 min |
| Fig. 8 | `experiments/fig08.sh` | ~11 min |
| Figs. 1(b,c), 6, 7, 8 | `experiments/run_all.sh` | ~23 min |
| Fig. 9 (simulation) | `experiments/fig09.sh` | ~2 min |
| Fig. 10 (simulation) | `experiments/fig10.sh` | ~1 h |
| Table 4 | `nix-shell shell.nix --run "python3 analysis/tab04.py"` | seconds |

Options of the testbed scripts: `--out DIR` to write somewhere else, `--plot-only` to replot existing results.

Failed runs (e.g. a RoCE lock-up of the FPGA prototype) are retried automatically from freshly
programmed FPGAs; the logs of every attempt are kept in `results/latest/attempts/`.

## Rebuilding the bitstreams (optional)

`bitstreams/` holds the FPGA images used in the paper. To rebuild them (Vivado 2023.2, several hours
per design):

```bash
./fetch.sh --hw
./build_bitstreams.sh            # all five; --install replaces the ones in bitstreams/
```
