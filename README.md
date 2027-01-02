# Xyragen Kernel Distribution

XKD is an independent x86_64 monolithic kernel written entirely in NASM assembly. It has a custom bootloader for Legacy BIOS and UEFI. The kernel is licensed under GPL-3.0-or-later; see LICENSE.

## Setup and build

Needed tools: nasm, GNU ld, objcopy, lld-link from LLVM, python3, qemu-system-x86_64, and OVMF firmware for UEFI runs.

tools/setup.sh: checks the needed tools and installs missing packages with the system package manager; use --check to only report
make deps: runs tools/setup.sh --check

make: builds the kernel, bootloader and build/xkd.img with the default configuration
make defconfig: resets build/.config to configs/x86_64_defconfig
make menuconfig: prompts for each configuration option
make olddefconfig: keeps build/.config values and fills in new symbols
make run: boots the image in QEMU with Legacy BIOS and serial output on stdio
make run-uefi: boots the image in QEMU with OVMF; set OVMF_CODE and OVMF_VARS when the firmware is in a nonstandard path
make test: boots under BIOS and UEFI and checks the self test summary
make install DEVICE=/dev/sdX: writes build/xkd.img to an unmounted USB disk or other block device
make clean: removes build/

run, run-uefi and the test runner use KVM when /dev/kvm is readable and writable and QEMU supports it; otherwise they use software emulation. Set QEMU_ACCEL=tcg to force software emulation or QEMU_ACCEL=kvm to require KVM.

## Layout

docs: architecture, roadmap and testing notes
src/boot: BIOS MBR and second stage, UEFI loader
src/kernel: kernel source, assembly only
src/user: ring 3 programs
tools: image builder and configuration tool
tests: QEMU boot test runner
configs: default build configurations

## Status

The kernel boots under BIOS and UEFI and runs 71 self tests covering boot info, E820, CPU detection, SMEP and SMAP, physical and virtual memory, kernel page permissions, the heap, interrupts, the PIT and local APIC timers, the RTC wall clock, spinlocks, the scheduler, PCI access and a device registry with privacy gated driver binding rules, the privacy policy engine, per process capabilities and pipes, open file inheritance on fork, process groups, AHCI SATA sector reads and writes, an NVMe block driver with identify, sector reads, writes and flush, a FAT16 driver with long file name reads and writes, UTF-8 and UTF-16 names and 8.3 aliases, a FAT32 driver with long file name lookup, UTF-8 and UTF-16 names, writes, deletes and 8.3 aliases, a read only ext4 driver with extent trees and holes, a read only exFAT driver with long names, contiguous and FAT chained files, demand paging with a program break and an on demand stack, ELF64 loading, user memory copy helpers, user address space teardown, a process table with fork, wait and exec, ring 3 fault isolation and timer preemption, a virtual filesystem layer with mount points and per mount ramfs instances, a ramfs file system with directories, listing, rename and generation tagged open files, a ring 3 program that uses system calls, pipes, directories and files, POSIX error numbers on system call failures, console descriptors 0 to 2, reference counted pipe descriptors with pipe2, POSIX wait status encoding, uname, getppid, session ids, chdir and getcwd, file modes, ownership, umask, chmod and chown, permission checks for non-root processes, kill with pending signal delivery, execve with argv and envp, descriptor access flags with O_APPEND, shared open file descriptions for dup, dup2 and fork, signal dispositions, masks and sigreturn, directory search permission checks, EINTR on blocking pipes, and a user space C ABI wrapper library in NASM. Build options come from a Kconfig style system in tools/kconfig.py. See docs/roadmap.md for what is done and what is planned.
