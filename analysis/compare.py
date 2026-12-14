#!/usr/bin/env python3
"""Compare the testbed numbers the paper quotes with a new set of logs.

    python3 analysis/compare.py <new results dir> [--ref data/paper_logs]

Every metric is computed the same way for both directories (from the same log
files the paper's figures are plotted from) and printed next to the value the
paper text states. Metrics whose logs are missing in a directory print "-".
"""
import argparse
import contextlib
import io
import os
import re
import sys
import warnings

import numpy as np

warnings.filterwarnings("ignore")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import plot_benchmarks as pb  # noqa: E402

MiB = 1048576


def have(d, *files):
    return all(os.path.exists(os.path.join(d, f)) for f in files)


def fig1(d, m):
    if not have(d, "jigsaw-nw-attached.log", "cpu-attached-remote.log"):
        return
    _, dd, _ = pb.parse_logs(d, {"Jigsaw": "jigsaw-nw-attached.log", "CPU-attached": "cpu-attached-remote.log"})
    x = dd[dd["size"] == MiB]
    for op in ("h2d", "d2h"):
        j = x[(x.op == op) & (x.variant == "Jigsaw")]
        c = x[(x.op == op) & (x.variant == "CPU-attached")]
        if len(j) and len(c):
            m[f"Fig 1(b) DMA throughput Jigsaw/CPU-attached, 1 MiB {op.upper()}"] = j["val"].mean() / c["val"].mean()
            m[f"Fig 1(c) DMA latency reduction vs CPU-attached, 1 MiB {op.upper()} [%]"] = \
                100 * (1 - j["latency_ns"].mean() / c["latency_ns"].mean())


def fig7(d, m):
    if not have(d, "jigsaw-baseline.log", "jigsaw-nw-attached.log"):
        return
    mm, da, cp = pb.parse_logs(d, {"Baseline": "jigsaw-baseline.log", "Jigsaw": "jigsaw-nw-attached.log"})
    g = mm.groupby(["size", "op", "variant"])["val"].agg(pb.gmean).reset_index()
    t = g.pivot_table(index=["size", "op"], columns="variant", values="val").reset_index()
    t["r"] = t["Jigsaw"] / t["Baseline"]
    for op in ("read", "write"):   # the plotted sizes, 1..8 B
        m[f"Fig 7(a) MMIO {op} latency Jigsaw/Baseline (gmean, 1-8 B)"] = pb.gmean(t[(t.op == op) & (t["size"] <= 8)]["r"])
    g = da.groupby(["size", "op", "variant"])["val"].agg(pb.gmean).reset_index()
    t = g.pivot_table(index=["size", "op"], columns="variant", values="val").reset_index()
    for op in ("h2d", "d2h"):
        r = t[(t["size"] == MiB) & (t.op == op)]
        m[f"Fig 7(b) DMA throughput Jigsaw/Baseline, 1 MiB {op.upper()} [%]"] = float(100 * r["Jigsaw"] / r["Baseline"])
    s = cp.groupby(["size", "variant", "cycles"])["time_ns"].agg(pb.gmean).reset_index()
    t = s.pivot_table(index=["size", "cycles"], columns="variant", values="time_ns").reset_index()
    t["r"] = t["Jigsaw"] / t["Baseline"]
    rc = t.groupby("cycles")["r"].agg(pb.gmean)
    m["Fig 7(c) runtime Jigsaw/Baseline, 400 ns compute (gmean over sizes)"] = rc.loc[rc.index.min()]
    m["Fig 7(c) runtime Jigsaw/Baseline, 4 ms compute (gmean over sizes)"] = rc.loc[rc.index.max()]


ALLMAP = {"Baseline (BM)": "no-virt-jigsaw-baseline.log", "Baseline": "jigsaw-baseline.log",
          "Jigsaw-minus-NW (BM)": "no-virt-jigsaw-minus-nw.log", "Jigsaw-minus-NW": "jigsaw-minus-nw.log",
          "Jigsaw (BM)": "no-virt-jigsaw-nw-attached.log", "Jigsaw": "jigsaw-nw-attached.log"}


def fig8(d, m):
    if not have(d, *ALLMAP.values()):
        return
    _, da, _ = pb.parse_logs(d, ALLMAP)
    g = da.groupby(["size", "op", "variant"])["val"].agg(pb.gmean).reset_index()
    T = g.pivot_table(index=["size", "op"], columns="variant", values="val").reset_index()
    for name, ref, var in (("(a) protocol", "Baseline (BM)", "Jigsaw-minus-NW (BM)"),
                           ("(b) network", "Jigsaw-minus-NW (BM)", "Jigsaw (BM)"),
                           ("(c) virtualization, baseline", "Baseline (BM)", "Baseline"),
                           ("(c) virtualization, Jigsaw", "Jigsaw (BM)", "Jigsaw")):
        x = T[[ref, var]].dropna()
        m[f"Fig 8{name}: DMA throughput reduction, 1 - gmean(var)/gmean(ref) [%]"] = 100 * (1 - pb.gmean(x[var]) / pb.gmean(x[ref]))
    s = da[(da["size"] == 4096) & (da["op"] == "h2d") & (da["variant"] == "Jigsaw")]
    lat = pb.gmean(s["latency_ns"]) / 1000
    init = pb.gmean(s["mmio_done_ns"]) / 1000
    m["Fig 8(d) Jigsaw 4 KiB H2D: setup share of latency [%]"] = 100 * init / lat
    m["Fig 8(d) Jigsaw 4 KiB H2D: total latency [us]"] = lat


def fig6(d, m):
    files = {"Baseline": "jigsaw-baseline-cs6.log", "Jigsaw": "jigsaw-nw-attached-cs6.log",
             "SW-Forwarder": "jigsaw-sw-forwarder-cs6.log"}
    if not have(d, *files.values()):
        return
    apps = pb.parse_app_summary(d, files)
    sub = apps[(apps["cycles_scale"] == 6) & (apps["set"] == "long") & (apps["app"] != "oclprintf")]
    t = sub.pivot_table(index="app", columns="variant", values="total_us").reset_index()
    t["j"] = t["Jigsaw"] / t["Baseline"]
    t["s"] = t["SW-Forwarder"] / t["Baseline"]
    gj, gs = pb.gmean(t["j"]), pb.gmean(t["s"])
    m["Fig 6 Jigsaw slowdown vs Baseline, geomean [%]"] = 100 * (gj - 1)
    w = t.loc[t["j"].idxmax()]
    m[f"Fig 6 Jigsaw slowdown vs Baseline, worst app [%] (worst: {w['app']})"] = 100 * (w["j"] - 1)
    m["Fig 6 vfio-fwd slowdown vs Baseline, geomean [%]"] = 100 * (gs - 1)
    m["Fig 6 vfio-fwd overhead / Jigsaw overhead"] = (gs - 1) / (gj - 1)


# value quoted in the paper text, by metric prefix
PAPER = {
    "Fig 1(b) DMA throughput Jigsaw/CPU-attached, 1 MiB H2D": 2.7,
    "Fig 1(b) DMA throughput Jigsaw/CPU-attached, 1 MiB D2H": 2.7,
    "Fig 1(c) DMA latency reduction vs CPU-attached, 1 MiB H2D": 63,
    "Fig 1(c) DMA latency reduction vs CPU-attached, 1 MiB D2H": 63,
    "Fig 7(a) MMIO read": 2.0, "Fig 7(a) MMIO write": 1.08,
    "Fig 7(b) DMA throughput Jigsaw/Baseline, 1 MiB H2D": 78.8,
    "Fig 7(b) DMA throughput Jigsaw/Baseline, 1 MiB D2H": 77.3,
    "Fig 7(c) runtime Jigsaw/Baseline, 400 ns": 1.68, "Fig 7(c) runtime Jigsaw/Baseline, 4 ms": 1.01,
    "Fig 8(a)": 32.8, "Fig 8(b)": 52.2, "Fig 8(c) virtualization, baseline": 63.4,
    "Fig 8(c) virtualization, Jigsaw": 28.5,
    "Fig 8(d) Jigsaw 4 KiB H2D: setup share": 45.6, "Fig 8(d) Jigsaw 4 KiB H2D: total latency": 40.6,
    "Fig 6 Jigsaw slowdown vs Baseline, geomean": 9.9, "Fig 6 Jigsaw slowdown vs Baseline, worst": 46,
    "Fig 6 vfio-fwd slowdown vs Baseline, geomean": 24.5, "Fig 6 vfio-fwd overhead / Jigsaw": 2.5,
}


def metrics(d):
    m = {}
    for f in (fig1, fig7, fig8, fig6):
        try:
            with contextlib.redirect_stdout(io.StringIO()):   # the parsers' progress lines
                f(d, m)
        except Exception as e:  # a partial results directory
            m[f"{f.__name__}: error"] = str(e)
    return m


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("new")
    ap.add_argument("--ref", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "paper_logs"))
    a = ap.parse_args()
    ref, new = metrics(a.ref), metrics(a.new)
    keys = list(ref) + [k for k in new if k not in ref]

    def paper(k):
        for p, v in PAPER.items():
            if k.startswith(p):
                return v
        return None

    def f(v):
        return "-" if v is None else (v if isinstance(v, str) else f"{v:8.2f}")

    print(f"{'metric':78} {'paper':>8} {'paper logs':>10} {'new':>8}")
    for k in keys:
        print(f"{k[:78]:78} {f(paper(k)):>8} {f(ref.get(k)):>10} {f(new.get(k)):>8}")


if __name__ == "__main__":
    main()
