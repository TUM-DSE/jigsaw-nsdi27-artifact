# Shared by the experiments/figNN.sh scripts. Sourced.
#
#   figNN.sh [--out DIR] [--tries N] [--plot-only] [--paper]
#     --out DIR     results directory (default results/latest, shared by all figures)
#     --tries N     attempts per configuration before giving up (default 5)
#     --plot-only   do not run experiments, only plot and compare what is in DIR
#     --paper       plot the paper's own logs (data/paper_logs/), nothing runs
source "$(dirname "${BASH_SOURCE[0]}")/env.sh"
in_nix_shell "$@"
set -u

OUT=$ROOT/results/latest; PLOT_ONLY=0; TRIES=5
while [ $# -gt 0 ]; do
    case $1 in
        --out)       OUT=$2; shift 2 ;;
        --plot-only) PLOT_ONLY=1; shift ;;
        --tries)     TRIES=$2; shift 2 ;;
        --paper)     OUT=$ROOT/data/paper_logs; PLOT_ONLY=1; shift ;;
        *) die "unknown option $1" ;;
    esac
done
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)

# arm <arm> [--cycles-scale N]: run one configuration unless its log is already in OUT
arm() {
    [ "$PLOT_ONLY" = 1 ] && return 0
    "$AE_DIR/run_arm.sh" "$@" --out "$OUT" --tries "$TRIES" --skip-existing || die "experiment $* failed"
}

# plot the testbed figures from OUT and print the paper-vs-new comparison
plot_testbed() {
    log "plotting from $OUT"
    python3 "$ANALYSIS/plot_benchmarks.py" "$OUT" >"$OUT/plot.log" 2>&1 || { tail -20 "$OUT/plot.log"; die "plotting failed"; }
    python3 "$ANALYSIS/compare.py" "$OUT" 2>/dev/null | grep -E "^(metric|$1)" | tee "$OUT/compare-$(basename "$0" .sh).txt"
}
