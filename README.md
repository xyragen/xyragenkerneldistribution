# Xyragen Kernel Distribution (XKD)

XKD is an independent x86_64 monolithic kernel written entirely in NASM assembly. It has a custom bootloader for Legacy BIOS and UEFI, and targets low latency, high throughput, hardware privacy, and real time scheduling.

## Build

Requirements: nasm, GNU ld, objcopy, lld-link (LLVM), python3, qemu-system-x86_64, OVMF firmware for UEFI runs.

```
make            # kernel, bootloader and build/xkd.img
make run        # boot the image in QEMU (Legacy BIOS) with serial on stdio
make run-uefi   # boot the image in QEMU with OVMF (UEFI)
make test       # boot under BIOS and UEFI, check the self test summary
make clean
```

## Layout

```
docs/       architecture, roadmap and testing notes
src/boot/   BIOS MBR and second stage, UEFI loader
src/kernel/ kernel source (assembly only)
tools/      image builder, Kconfig tool and test helpers
tests/      QEMU boot tests
```

The kernel is licensed under GPL-3.0-or-later (see LICENSE).
