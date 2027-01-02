#!/usr/bin/env bash
# Copyright (C) 2026 Xyragen
# SPDX-License-Identifier: GPL-3.0-or-later
# Boots build/xkd.img under Legacy BIOS or UEFI and checks the self test summary.
# Usage: tests/runQemu.sh [bios|uefi]

set -u

mode="${1:-bios}"
image="${XKD_IMAGE:-build/xkd.img}"
nvme="${XKD_NVME_IMAGE:-build/nvme.img}"
log="build/test-${mode}.log"
qemu="${QEMU:-qemu-system-x86_64}"
accel="${QEMU_ACCEL:-auto}"
ovmf_code="${OVMF_CODE:-}"
ovmf_vars="${OVMF_VARS:-}"
if [ -z "$ovmf_code" ]; then
    for dir in /usr/share/edk2/OvmfX64 /usr/share/OVMF /usr/share/ovmf \
            /usr/share/edk2-ovmf/x64 /usr/share/edk2/x64; do
        if [ -f "$dir/OVMF_CODE.fd" ] && [ -f "$dir/OVMF_VARS.fd" ]; then
            ovmf_code="$dir/OVMF_CODE.fd"
            ovmf_vars="$dir/OVMF_VARS.fd"
            break
        fi
    done
fi

if [ "$accel" = "auto" ]; then
    if [ -r /dev/kvm ] && [ -w /dev/kvm ] \
            && "$qemu" -accel help 2>/dev/null | grep -qx kvm; then
        accel=kvm
    else
        accel=tcg
    fi
fi
if [ "$accel" != "kvm" ] && [ "$accel" != "tcg" ]; then
    echo "usage: QEMU_ACCEL must be auto, kvm or tcg" >&2
    exit 2
fi

if [ ! -f "$nvme" ]; then
    python3 tools/buildImage.py nvme --out "$nvme" >/dev/null || exit 1
fi

common=(-machine q35 -m 256M -display none -serial stdio -no-reboot
        -device isa-debug-exit,iobase=0x501,iosize=0x04
        -drive file="$nvme",format=raw,if=none,id=xkdnvme
        -device nvme,drive=xkdnvme,serial=XKDNVME)
if [ "$accel" = "kvm" ]; then
    common+=(-accel kvm -cpu host)
fi
echo "test ${mode}: accel ${accel}"

if [ "$mode" = "bios" ]; then
    timeout 25 "$qemu" "${common[@]}" \
        -drive format=raw,file="$image" > "$log" 2>&1
    status=$?
elif [ "$mode" = "uefi" ]; then
    if [ ! -f "$ovmf_code" ] || [ ! -f "$ovmf_vars" ]; then
        echo "test uefi: SKIP (OVMF firmware not found)"
        exit 0
    fi
    cp "$ovmf_vars" build/OVMF_VARS.fd
    timeout 45 "$qemu" "${common[@]}" \
        -drive if=pflash,format=raw,readonly=on,file="$ovmf_code" \
        -drive if=pflash,format=raw,file=build/OVMF_VARS.fd \
        -drive format=raw,file="$image" > "$log" 2>&1
    status=$?
else
    echo "usage: $0 [bios|uefi]" >&2
    exit 2
fi

tr -d '\r' < "$log" | grep -E '^(XKD|\[PASS\]|\[FAIL\]|selftest:|PANIC)' || true

if [ "$status" -eq 1 ] && grep -q 'selftest: .* 0 failed' "$log" \
        && ! grep -q '^\[FAIL\]' "$log" && ! grep -q '^PANIC' "$log" \
        && ! grep -q 'XKD UEFI loader error' "$log"; then
    echo "test ${mode}: PASS"
    exit 0
fi

echo "test ${mode}: FAIL (qemu status ${status})"
tr -d '\r' < "$log" | tail -25
exit 1
