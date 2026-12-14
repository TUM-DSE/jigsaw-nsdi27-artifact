#!/usr/bin/env bash
# Build everything the experiments need, from the sources fetched by ./fetch.sh.
#
#   ./setup.sh              on amy or rose: this node and (over ssh, in parallel) the other node
#   ./setup.sh --node       this node only: Coyote driver, Coyote programs, QEMU
#   ./setup.sh <part>...    only the given parts: driver sw qemu guest image
#
# Per node (/nix/store is local to each node, so each node links its own binaries):
#   build/<node>/jigsaw_coyote.ko   Coyote driver for the running kernel (named jigsaw_coyote)
#   build/<node>/sw/...             host- and device-side programs of every system
#   build/<node>/qemu/              QEMU with the Jigsaw guest-facing device
# Once, shared by both nodes:
#   build/guest/bzImage             guest kernel (Linux 6.11-rc1 + Jigsaw guest changes)
#   build/guest/my_qemu_edu.ko      guest benchmark module (microbenchmarks + application traces)
#   build/guest/rootfs.img          guest root file system: Debian 13 (debootstrap), the module in
#                                   /modules, root auto-login on the serial console
# Takes ~15 min. Needs sudo (debootstrap) and network access (Debian mirror, nixpkgs, QEMU's meson wraps).
source "$(dirname "$0")/experiments/lib/env.sh"
in_nix_shell "$@"
set -eu
JOBS=$(nproc)
[ -d "$COYOTE/.git" ] || die "sources missing: run ./fetch.sh first"

# ---------------------------------------------------------- Coyote driver --
# Built against the running kernel. On NixOS the headers are not under /lib/modules:
# take the booted system's kernel.dev (KERNELDIR overrides).
build_driver() {
    local kdir=${KERNELDIR:-}
    if [ -z "$kdir" ]; then
        if [ -d /lib/modules/$(uname -r)/build ]; then
            kdir=/lib/modules/$(uname -r)/build
        elif [ -e /run/booted-system/flake ]; then
            log "driver: fetching the booted kernel's headers (kernel.dev)"
            local dev
            dev=$(nix build --no-link --print-out-paths \
                "path:$(realpath /run/booted-system/flake)#nixosConfigurations.$HOST.config.boot.kernelPackages.kernel.dev")
            kdir=$dev/lib/modules/$(uname -r)/build
        fi
    fi
    [ -d "$kdir" ] || die "driver: no kernel headers for $(uname -r); set KERNELDIR"
    log "driver: building against $kdir"
    rm -rf "$BUILD/driver"; mkdir -p "$BUILD"; cp -r "$COYOTE/driver" "$BUILD/driver"
    make -C "$BUILD/driver" KERNELDIR="$kdir" TARGET_PLATFORM=ultrascale_plus -j"$JOBS" >"$BUILD/driver.log" 2>&1 \
        || { tail -20 "$BUILD/driver.log"; die "driver build failed ($BUILD/driver.log)"; }
    cp "$BUILD/driver/build/jigsaw_coyote.ko" "$BUILD/jigsaw_coyote.ko"
    log "driver: $BUILD/jigsaw_coyote.ko"
}

# -------------------------------------------------------- Coyote programs --
# <example>/<variant> of every program the experiments run
SW_TARGETS="
jigsaw_baseline/sw
jigsaw_baseline/sw_no_vm
jigsaw_minus_nw/sw
jigsaw_minus_nw/sw_no_vm
jigsaw_host_controller/sw
jigsaw_host_controller/sw_no_vm
jigsaw_device_controller/sw
jigsaw_baseline_rdma/sw_client_coyote_api
jigsaw_baseline_rdma/sw_server_coyote_api
jigsaw_sw_forwarder/sw_host
jigsaw_sw_forwarder/sw_device
"
build_sw() {
    local t b
    for t in $SW_TARGETS; do
        b=$BUILD/sw/$t
        log "sw: $t"
        mkdir -p "$b"
        { cmake -S "$COYOTE/examples/$t" -B "$b" -DCMAKE_BUILD_TYPE=Release && cmake --build "$b" -j"$JOBS"; } \
            >"$b.log" 2>&1 || { tail -20 "$b.log"; die "sw build failed: $t ($b.log)"; }
        [ -x "$b/test" ] || die "sw: no binary for $t"
    done
}

# ------------------------------------------------------------------- QEMU --
build_qemu() {
    local b=$BUILD/qemu
    log "qemu: configuring in $b"
    mkdir -p "$b"
    ( cd "$b" && "$QEMU_SRC/configure" --target-list=x86_64-softmmu --enable-kvm --enable-numa \
        --disable-docs --disable-werror ) >"$b.configure.log" 2>&1 \
        || { tail -20 "$b.configure.log"; die "qemu configure failed ($b.configure.log)"; }
    log "qemu: building"
    make -C "$b" -j"$JOBS" >"$b.log" 2>&1 || { tail -20 "$b.log"; die "qemu build failed ($b.log)"; }
    log "qemu: $b/qemu-system-x86_64"
}

# --------------------------------------- guest kernel and benchmark module --
# The guest kernel (Linux 6.11-rc1) predates GCC 15; the paper's guest kernel was built with GCC 14.
build_guest() {
    mkdir -p "$GUEST"
    log "guest: kernel ($(git -C "$LINUX" rev-parse --short HEAD))"
    cp "$LINUX/linux-disagg-shmem-config" "$LINUX/.config"
    local kmake=(make -C "$LINUX" CC="$GUEST_CC" HOSTCC="$GUEST_CC")
    { "${kmake[@]}" olddefconfig && "${kmake[@]}" -j"$JOBS" bzImage modules; } >"$GUEST/kernel.log" 2>&1 \
        || { tail -20 "$GUEST/kernel.log"; die "guest kernel build failed ($GUEST/kernel.log)"; }
    cp "$LINUX/arch/x86/boot/bzImage" "$GUEST/bzImage"
    log "guest: benchmark module my_qemu_edu.ko"
    "${kmake[@]}" M="$LINUX/qemu_edu" modules >"$GUEST/module.log" 2>&1 \
        || { tail -20 "$GUEST/module.log"; die "guest module build failed ($GUEST/module.log)"; }
    cp "$LINUX/qemu_edu/my_qemu_edu.ko" "$GUEST/my_qemu_edu.ko"
    log "guest: $GUEST/bzImage $GUEST/my_qemu_edu.ko"
}

# ----------------------------------------------------------- guest image --
# A minimal Debian 13 (trixie) root file system with systemd, written straight into a 10 GiB
# ext4 image (no partition table: the guest boots with root=/dev/sda). The benchmark module goes to
# /modules/my_qemu_edu.ko; root logs in automatically on the serial console so the experiment
# scripts can load the module. Built in /tmp (local disk; root cannot write to an NFS home).
build_image() {
    [ -f "$GUEST/my_qemu_edu.ko" ] || die "image: build the guest module first (./setup.sh guest)"
    local tmp; tmp=$(mktemp -d /tmp/jigsaw-guest.XXXXXX)
    local r=$tmp/root
    log "image: debootstrap Debian 13 into $r"
    sudo env PATH="$PATH" debootstrap --variant=minbase --include=systemd-sysv,udev,kmod,procps \
        trixie "$r" http://deb.debian.org/debian >"$GUEST/debootstrap.log" 2>&1 \
        || { tail -20 "$GUEST/debootstrap.log"; sudo rm -rf "$tmp"; die "debootstrap failed ($GUEST/debootstrap.log)"; }
    echo jigsaw-guest | sudo tee "$r/etc/hostname" >/dev/null
    echo '/dev/sda / ext4 defaults 0 1' | sudo tee "$r/etc/fstab" >/dev/null
    sudo mkdir -p "$r/etc/systemd/system/serial-getty@ttyS0.service.d" "$r/modules"
    printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin root --noclear --keep-baud 115200,57600,38400,9600 - $TERM\n' \
        | sudo tee "$r/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf" >/dev/null
    sudo install -m 0644 "$GUEST/my_qemu_edu.ko" "$r/modules/my_qemu_edu.ko"
    sudo truncate -s 10G "$tmp/rootfs.img"
    sudo "$(command -v mkfs.ext4)" -q -F -L jigsaw-guest -d "$r" "$tmp/rootfs.img"
    sudo chown "$(id -u):$(id -g)" "$tmp/rootfs.img"
    cp --sparse=always "$tmp/rootfs.img" "$GUEST/rootfs.img"
    sudo rm -rf "$tmp"
    log "image: $GUEST/rootfs.img"
}

# ------------------------------------------------------------------ main --
case ${1:-all} in
    all)
        [ -n "$PEER" ] || die "no peer node: set JIGSAW_PEER, or run ./setup.sh --node on each node"
        mkdir -p "$ROOT/build"
        log "building on $PEER in the background (log: build/$PEER-setup.log)"
        on_peer "./setup.sh --node" >"$ROOT/build/$PEER-setup.log" 2>&1 &
        peer_pid=$!
        build_driver; build_sw; build_qemu; build_guest; build_image
        wait $peer_pid || { tail -20 "$ROOT/build/$PEER-setup.log"; die "setup on $PEER failed"; }
        log "setup done on $HOST and $PEER"
        ;;
    --node)
        build_driver; build_sw; build_qemu
        log "setup done on $HOST"
        ;;
    *)
        for p in "$@"; do
            case $p in
                driver) build_driver ;; sw) build_sw ;; qemu) build_qemu ;;
                guest) build_guest ;; image) build_image ;;
                *) die "unknown part: $p (driver sw qemu guest image)" ;;
            esac
        done
        ;;
esac
