# Pinned build and analysis environment for the Jigsaw NSDI'27 artifact.
# Every ae/ script runs inside it: nix-shell ae/shell.nix --run '...'
{ pkgs ? import (fetchTarball {
    # nixos-26.05, 2026-12-14
    url = "https://github.com/NixOS/nixpkgs/archive/d80303f81960ce9fb2a936d5346dc2d84b847b6f.tar.gz";
    sha256 = "0szvswr9q98a1ia1nsjb7jwxlh6bq5r05qc2x9mvjx6hp8swm9x8";
  }) {} }:

pkgs.mkShell {
  name = "jigsaw-ae";

  buildInputs = with pkgs; [
    boost
    rdma-core
    numactl
    glib
    pixman
    zlib
    libslirp
  ];

  nativeBuildInputs = with pkgs; [
    # Coyote software and driver
    gcc gnumake cmake pkg-config
    # guest kernel and kernel modules
    flex bison bc perl elfutils openssl kmod cpio
    # guest VM image
    debootstrap e2fsprogs
    # QEMU
    meson ninja
    # running the experiments
    expect numactl util-linux procps pciutils coreutils gnugrep gnused gawk
    # QEMU's configure, plots and tables
    (python3.withPackages (ps: with ps; [ distlib tomli numpy pandas scipy matplotlib seaborn ]))
    cloc
  ];

  hardeningDisable = [ "all" ];

  shellHook = ''
    export Boost_INCLUDE_DIR="${pkgs.boost.dev}/include"
    export BOOST_ROOT="${pkgs.boost}"
    # the guest kernel (Linux 6.11-rc1) predates GCC 15; the paper's guest kernel was built with GCC 14
    export GUEST_CC="${pkgs.gcc14}/bin/gcc"
  '';
}
