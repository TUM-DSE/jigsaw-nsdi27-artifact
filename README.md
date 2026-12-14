# Jigsaw — NSDI'27 Artifact

Scripts to reproduce the evaluation of *Jigsaw* (NSDI'27).

## Testbed access (for AE reviewers)

The testbed experiments need two servers with Alveo U280 FPGAs. We provide ours:

| | |
|---|---|
| Nodes | **amy** and **rose**: AMD EPYC 7413 (24 cores), Linux 6.18, one Alveo U280 each |
| Network | 100 Gbps through a switch |
| Access | contact us through HotCRP: we create your account (ssh key) and book you a time slot |
| Exclusive use | one reviewer at a time; do not run anything else on amy or rose during your slot |
| Provided | passwordless `sudo`, ssh between the nodes, Nix, Vivado hardware manager (`xilinx-shell`) |

- Log into either node: it acts as the host server, the other one as the device server.
- Check that `ssh rose` works from amy (and `ssh amy` from rose); the scripts drive the other node.
- The simulations (Figs. 9, 10) and Table 4 need no testbed: any x86-64 Linux machine with Nix.

## Clone and set up (~25 min)

```bash
ssh amy
git clone https://github.com/TUM-DSE/jigsaw-nsdi27-artifact.git
cd jigsaw-nsdi27-artifact
./fetch.sh      # sources at the paper's commits, into src/
./setup.sh      # builds driver, host/device programs, QEMU, guest kernel and VM image on both nodes
```

## Run

Each script:
- runs the experiments of one figure (on amy/rose, or locally for the simulations);
- plots the figure into `results/latest/`;
- prints the paper's numbers next to the new ones.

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

Options of the testbed scripts:
- `--out DIR`: write results to DIR instead of `results/latest/`;
- `--tries N`: attempts per configuration (default 5, see below);
- `--plot-only`: only replot existing results.

## Failures and retries

- Every attempt starts by reprogramming both FPGAs.
- An attempt fails if a program does not start, the run times out, or a U280 reports RoCE
  retransmissions or PSN drops (the prototype's RoCE stack can lock up after retransmissions).
- Failed attempts are retried, up to 5 times (`--tries N` to change).
- Logs of every attempt, incl. the RoCE counters (`nstats.log`): `results/latest/attempts/<log>.<n>/`.
- Rerunning a script skips configurations that already finished.

## Troubleshooting

- **A run fails 5 times**: rerun the script (finished configurations are skipped).
- **A U280 is off the PCIe bus** (e.g. "the U280's root port ... is missing", or a node crashed):
  - on the affected node, run `experiments/recover_u280.sh`:
    - card on the bus: nothing to do;
    - root port present: wakes it and rescans (no reboot);
    - root port missing: programs the card over JTAG, then asks for a warm reboot.
  - Tell us before rebooting, then run `experiments/recover_u280.sh --reboot`
    (it refuses while others are logged in or their processes are busy).
  - After the node is back, run `experiments/recover_u280.sh` once more to check.
- **Other FPGAs on the nodes**: each node also has a Versal V80 used by others.
  - Our driver (`jigsaw_coyote`) binds only the U280.
  - The scripts never unload other drivers.
- **`fetch.sh` or `setup.sh` fails in a download**: rerun it (needs GitHub and the Debian mirror).

## Rebuilding the bitstreams (optional)

- `bitstreams/` holds the five U280 images the paper used; the experiments program these.
- Rebuilding needs Vivado 2023.2 and a U280 license:
  - on the testbed: provided (`xilinx-shell`);
  - elsewhere: `export VIVADO_SETTINGS=/path/to/Vivado/2023.2/settings64.sh`.
- Build times on our build server: 1.3 h to 4.4 h per bitstream (table below).

```bash
./fetch.sh --hw                  # also fetches Coyote's network stack
```

| Bitstream | Used by | Rebuild | Time |
|---|---|---|---|
| `jigsaw_baseline` | Baseline (accelerator attached locally): Figs. 6, 7, 8 | `./build_bitstreams.sh jigsaw_baseline` | ~1.3 h |
| `jigsaw_minus_nw` | Jigsaw protocol without the network: Fig. 8 | `./build_bitstreams.sh jigsaw_minus_nw` | ~1.4 h |
| `jigsaw_host_controller` | Jigsaw, host server: Figs. 1, 6, 7, 8 | `./build_bitstreams.sh jigsaw_host_controller` | ~3.5 h |
| `jigsaw_device_controller` | Jigsaw, device server: Figs. 1, 6, 7, 8 | `./build_bitstreams.sh jigsaw_device_controller` | ~4.0 h |
| `jigsaw_baseline_rdma` | vfio-fwd and CPU-attached, both servers: Figs. 1, 6 | `./build_bitstreams.sh jigsaw_baseline_rdma` | ~4.4 h |

- No argument: builds all five.
- Output: `build/hw/<bitstream>/bitstreams/cyt_top.bit`.
- `--install` (e.g. `./build_bitstreams.sh --install jigsaw_baseline`): also replaces the image in
  `bitstreams/`, so the experiments use it.
