#!/usr/bin/env bash
# Bring a node's Alveo U280 back onto the PCIe bus. Run it ON the affected node.
#
#   experiments/recover_u280.sh            check, then recover without rebooting where possible
#   experiments/recover_u280.sh --reboot   also warm-reboot the node if that is the only way
#
# Cases (from the most to the least common):
#   1. the U280 is on the bus                          -> nothing to do
#   2. its root port exists, the card is not listed    -> wake the port, take it out of reset, rescan
#   3. its root port is missing (the card did not link when the node booted; e.g. after a crash)
#                                                      -> program the card over JTAG, then a warm
#                                                         reboot (the image survives it and the card
#                                                         links); only with --reboot
# A warm reboot affects everyone on the node: it is refused while anyone else is logged in or has
# processes running, and you should tell us first.
source "$(dirname "$0")/lib/env.sh"
in_nix_shell "$@"
set -u
REBOOT=0; [ "${1:-}" = --reboot ] && REBOOT=1
IMAGE=$BITSTREAMS/jigsaw_baseline/cyt_top.bit     # any of our (XDMA) images links after a reboot

u280_here() {
    local d=/sys/bus/pci/devices/$U280_BDF
    [ -e "$d" ] && [ "$(cat $d/vendor)" = 0x10ee ] && [ "$(basename "$(dirname "$(readlink -f $d)")")" = "$U280_PORT" ]
}
status() { log "U280 $U280_BDF: $(lspci -nn -s "${U280_BDF#0000:}" 2>/dev/null || echo absent); root port $U280_PORT: $([ -e /sys/bus/pci/devices/$U280_PORT ] && echo present || echo missing)"; }

status
if u280_here; then log "case 1: the U280 is on the bus, nothing to do"; exit 0; fi

if [ -e /sys/bus/pci/devices/$U280_PORT ]; then
    log "case 2: waking the root port, taking it out of reset, rescanning"
    s=/sys/bus/pci/devices/$U280_PORT
    echo on | sudo tee $s/power/control >/dev/null
    echo 0  | sudo tee $s/d3cold_allowed >/dev/null 2>&1
    sudo setpci -s "$U280_PORT" BRIDGE_CONTROL=0012
    sleep 2; echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 2
    if u280_here; then status; log "recovered without a reboot"; exit 0; fi
    log "still missing: continuing with case 3"
fi

log "case 3: programming the U280 over JTAG with $(basename "$(dirname "$IMAGE")")"
pkill -u "$(id -un)" -x hw_server 2>/dev/null
mkdir -p /tmp/jigsaw-ae-$(id -un)
out=$(cd /tmp/jigsaw-ae-$(id -un) && timeout 300 xilinx-shell -c "vivado -mode batch -nolog -nojournal -notrace \
          -source $AE_DIR/lib/program_u280.tcl -tclargs $IMAGE" 2>&1)
echo "$out" | grep -E 'SELECTED|PROGRAMMED|ERROR' >&2
echo "$out" | grep -q PROGRAMMED || die "JTAG programming failed: is the U280's USB-JTAG cable connected? (contact us)"

if [ -e /sys/bus/pci/devices/$U280_PORT ]; then   # the port exists after all: one more rescan
    echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 2
    if u280_here; then status; log "recovered without a reboot"; exit 0; fi
fi

if [ $REBOOT = 0 ]; then
    log "the card is programmed; a warm reboot of $HOST is needed for it to link."
    log "Tell us first, then rerun with --reboot (or: sudo systemctl reboot)."
    exit 1
fi
others=$(who | awk -v me="$(id -un)" '$1 != me' | wc -l)
busy=$(ps -eo user:32= | grep -vxE "root|$(id -un)|systemd-.*|messagebus|nscd|avahi|polkituser|telegraf|fluent-bit|node-exporter|lightdm|tincr|rpc|atd|xrdp" | sort -u | tr '\n' ' ')
[ "$others" = 0 ] || die "others are logged in on $HOST ($(who | awk '{print $1}' | sort -u | tr '\n' ' ')): not rebooting"
cpu=$(ps -eo user:32=,pcpu= | awk -v me="$(id -un)" '$1 !~ /^(root|systemd-.*|messagebus|nscd|avahi|polkituser|telegraf|fluent-bit|node-exporter|lightdm|tincr|rpc|atd|xrdp)$/ && $1 != me {s += $2} END {print int(s)}')
[ "$cpu" -le 5 ] || die "other users' processes are busy on $HOST ($busy, ${cpu}% CPU): not rebooting"
[ -z "$busy" ] || log "other users' processes are idle (${cpu}% CPU): $busy"
log "warm-rebooting $HOST; after it is back, run this script again to check"
sudo systemctl reboot
