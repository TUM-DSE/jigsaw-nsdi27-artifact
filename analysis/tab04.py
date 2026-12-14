#!/usr/bin/env python3
"""Table 4: FPGA resource utilization on the Alveo U280, from the Vivado post-synthesis
hierarchical utilization reports in data/utilization/ (report_utilization -hierarchical,
Vivado 2023.2, May 2026 builds of the prebuilt bitstreams). No FPGA tools needed.

    python3 analysis/tab04.py
"""
import os
import re

D = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "utilization")
U280 = {"LUT": 1303680, "FF": 2607360, "BRAM": 2016}   # xcu280 totals (RAMB36 equivalents)


def rows(fname):
    """instance -> (LUTs, FFs, RAMB36 + RAMB18/2), first match per instance name"""
    out, cols = {}, None
    for line in open(os.path.join(D, fname)):
        if not line.startswith("|"):
            continue
        f = [c.strip() for c in line.strip().strip("|").split("|")]
        if f[0] == "Instance":
            cols = f
            continue
        if cols and f[0] and f[0] not in out:
            v = dict(zip(cols, f))
            try:
                out[f[0]] = (int(v["Total LUTs"]), int(v["FFs"]),
                             float(v["RAMB36"]) + float(v.get("RAMB18", 0)) / 2)
            except (KeyError, ValueError):
                pass
    return out


def line(name, v):
    l, r, b = v
    print(f"{name:28} {l:>9,} ({100*l/U280['LUT']:4.1f})  {r:>9,} ({100*r/U280['FF']:4.1f})  "
          f"{b:7.1f} ({100*b/U280['BRAM']:4.1f})")


shell, hc, dc = rows("jhc_shell_util.txt"), rows("jhc_ul_util.txt"), rows("jdc_ul_util.txt")
print(f"{'Entity':28} {'LUT (%)':>16}  {'Register (%)':>16}  {'BRAM (%)':>14}")
line("Coyote Shell", shell["shell_top"])
line("  RoCE Stack", shell["inst_roce_stack"])
line("Host Controller", hc["design_user_wrapper_0"])
line("  Control Interface", hc["inst_axi_ctrl_parser"])
line("Device Controller", dc["design_user_wrapper_0"])
line("  Trans. Gen.", dc["inst_txn_generator"])
line("  Control Interface", dc["inst_axi_ctrl_parser"])
print("Paper Table 4: Shell 239,047 (18.3) / 491,307 (18.8) / 250.0; RoCE 40,476 / 99,072 / 59.0;"
      "\n  Host Ctrl 17,753 / 30,548 / 51.0, ctrl if 1,113 / 805; Device Ctrl 16,526 / 28,235 / 59.5,"
      "\n  Trans. Gen. 1,278 / 2,532 / 8.5, ctrl if 572 / 211.")
