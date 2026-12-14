#!/usr/bin/env bash
# Run every testbed experiment of the paper once, then plot all testbed figures and print the
# comparison with the paper. Run on amy or rose (this node = host server, the other = device).
#   experiments/run_all.sh [--out DIR] [--tries N]   default results/<date-time>; results/latest points to it
# Testbed time: ~35 min (11 configurations, each from freshly programmed FPGAs).
# The simulation figures (fig09.sh, fig10.sh) are separate: they need no testbed.
source "$(dirname "$0")/lib/env.sh"
in_nix_shell "$@"
set -eu
OUT=$ROOT/results/$(date +%Y%m%d-%H%M); TRIES=5
while [ $# -gt 0 ]; do
    case $1 in
        --out)   OUT=$2; shift 2 ;;
        --tries) TRIES=$2; shift 2 ;;
        *) die "unknown option $1" ;;
    esac
done
mkdir -p "$OUT"; ln -sfn "$(cd "$OUT" && pwd)" "$ROOT/results/latest"
start=$(date +%s)
for f in fig07 fig08 fig01bc fig06; do
    log "===== $f"
    "$AE_DIR/$f.sh" --out "$OUT" --tries "$TRIES"
done
log "all testbed experiments done in $(( ($(date +%s) - start) / 60 )) min: $OUT"
python3 "$ANALYSIS/compare.py" "$OUT" 2>/dev/null | tee "$OUT/compare.txt"
