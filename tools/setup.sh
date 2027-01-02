#!/usr/bin/env bash
# Copyright (C) 2026 Xyragen
# SPDX-License-Identifier: GPL-3.0-or-later
# Checks or installs the build and test tools XKD needs.
# Usage: tools/setup.sh [--check|--install]

set -u

mode="${1:---install}"
missing=()

need_cmd() {
    if ! command -v "$1" >/dev/null 2>&1; then
        missing+=("$1")
    fi
}

need_cmd nasm
need_cmd ld
need_cmd objcopy
need_cmd lld-link
need_cmd python3
need_cmd qemu-system-x86_64
need_cmd mke2fs
need_cmd debugfs

ovmf_found=0
for dir in /usr/share/edk2/OvmfX64 /usr/share/OVMF /usr/share/ovmf \
        /usr/share/edk2-ovmf/x64 /usr/share/edk2/x64; do
    if [ -f "$dir/OVMF_CODE.fd" ] && [ -f "$dir/OVMF_VARS.fd" ]; then
        ovmf_found=1
        break
    fi
done

if [ "$mode" != "--check" ] && [ "$mode" != "--install" ]; then
    echo "usage: $0 [--check|--install]" >&2
    exit 2
fi

if [ "${#missing[@]}" -eq 0 ] && [ "$ovmf_found" -eq 1 ]; then
    echo "setup: all build tools and OVMF firmware found"
    exit 0
fi

if [ "$mode" = "--check" ]; then
    if [ "${#missing[@]}" -gt 0 ]; then
        echo "setup: missing commands: ${missing[*]}"
    fi
    if [ "$ovmf_found" -eq 0 ]; then
        echo "setup: OVMF firmware not found; set OVMF_CODE and OVMF_VARS for UEFI runs"
    fi
    exit 1
fi

packages=()
if command -v apt-get >/dev/null 2>&1; then
    packages=(nasm binutils lld python3 qemu-system-x86 ovmf e2fsprogs)
    install_cmd=(apt-get install -y)
elif command -v dnf >/dev/null 2>&1; then
    packages=(nasm binutils lld python3 qemu-system-x86 edk2-ovmf e2fsprogs)
    install_cmd=(dnf install -y)
elif command -v pacman >/dev/null 2>&1; then
    packages=(nasm binutils lld python qemu-system-x86 edk2-ovmf e2fsprogs)
    install_cmd=(pacman -S --needed --noconfirm)
elif command -v zypper >/dev/null 2>&1; then
    packages=(nasm binutils lld python3 qemu-x86 edk2-ovmf e2fsprogs)
    install_cmd=(zypper install -y)
elif command -v apk >/dev/null 2>&1; then
    packages=(nasm binutils lld python3 qemu-system-x86_64 ovmf e2fsprogs)
    install_cmd=(apk add)
else
    echo "setup: no supported package manager found; install: nasm, binutils, lld, python3, qemu-system-x86_64, e2fsprogs and OVMF" >&2
    exit 1
fi

if [ "$(id -u)" -eq 0 ]; then
    "${install_cmd[@]}" "${packages[@]}" || exit 1
elif command -v sudo >/dev/null 2>&1; then
    sudo "${install_cmd[@]}" "${packages[@]}" || exit 1
else
    echo "setup: run as root or install: ${packages[*]}" >&2
    exit 1
fi

exec "$0" --check
