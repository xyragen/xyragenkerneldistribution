#!/usr/bin/env python3
# Copyright (C) 2026 Xyragen
# SPDX-License-Identifier: GPL-3.0-or-later
"""Hybrid BIOS/UEFI disk image builder for XKD.

pack      builds the FAT16 volume with EFI/BOOT/BOOTX64.EFI and EFI/XKD/KERNEL.BIN
          and writes the BIOS stage two metadata include
assemble  combines the FAT volume with the BIOS MBR and stage two
"""

import argparse
import os
import struct
import sys

SECTOR = 512
PART_LBA = 2048
PART_SECTORS = 65536
SPC = 4
RESERVED = 1
NUM_FATS = 2
ROOT_ENTRIES = 512
ROOT_SECTORS = ROOT_ENTRIES * 32 // SECTOR
MEDIA = 0xF8
EOC = 0xFFFF
CLUSTER_SIZE = SPC * SECTOR


def fat_size(total_sectors):
    fatsz = 1
    while True:
        clusters = (total_sectors - RESERVED - ROOT_SECTORS - NUM_FATS * fatsz) // SPC
        need = ((clusters + 2) * 2 + SECTOR - 1) // SECTOR
        if need <= fatsz:
            return fatsz, clusters
        fatsz = need


def dirent_short(short, attr, cluster, size):
    return struct.pack(
        "<11sBBBHHHHHHHI", short, attr, 0, 0, 0, 0, 0,
        (cluster >> 16) & 0xFFFF, 0, 0, cluster & 0xFFFF, size)


def dirent(name, attr, cluster, size):
    base, _, ext = name.partition(".")
    if name in (".", ".."):
        short = name.ljust(11)
    else:
        short = base.ljust(8)[:8] + ext.ljust(3)[:3]
    return dirent_short(short.encode("ascii"), attr, cluster, size)


def lfn_checksum(short):
    total = 0
    for byte in short:
        total = (((total & 1) << 7) + (total >> 1) + byte) & 0xFF
    return total


def dirent_long(long_name, short, attr, cluster, size):
    chars = [ord(c) for c in long_name] + [0]
    while len(chars) % 13:
        chars.append(0xFFFF)
    count = len(chars) // 13
    checksum = lfn_checksum(short)
    entries = b""
    for seq in range(count, 0, -1):
        part = chars[(seq - 1) * 13:seq * 13]
        raw = struct.pack("<13H", *part)
        entry = bytearray(32)
        entry[0] = seq | (0x40 if seq == count else 0)
        entry[1:11] = raw[0:10]
        entry[11] = 0x0F
        entry[12] = 0
        entry[13] = checksum
        entry[14:26] = raw[10:22]
        entry[28:32] = raw[22:26]
        entries += bytes(entry)
    return entries + dirent_short(short, attr, cluster, size)


def make_boot_sector(fatsz):
    bs = bytearray(SECTOR)
    bs[0:3] = b"\xEB\x3C\x90"
    bs[3:11] = b"XKDVOL  "
    struct.pack_into(
        "<HBHBHHBHHHII", bs, 11,
        SECTOR, SPC, RESERVED, NUM_FATS, ROOT_ENTRIES,
        PART_SECTORS if PART_SECTORS < 65536 else 0,
        MEDIA, fatsz, 63, 255, PART_LBA,
        PART_SECTORS if PART_SECTORS >= 65536 else 0)
    struct.pack_into(
        "<BBBI11s8s", bs, 36, 0x80, 0, 0x29, 0x584B4431,
        b"XKD        ", b"FAT16   ")
    bs[510:512] = b"\x55\xAA"
    return bytes(bs)


def pad_cluster(data):
    if len(data) > CLUSTER_SIZE:
        raise ValueError("directory does not fit in one cluster")
    return data.ljust(CLUSTER_SIZE, b"\x00")


def pack(args):
    with open(args.kernel, "rb") as f:
        kernel = f.read()
    efi = b""
    if args.efi and os.path.exists(args.efi):
        with open(args.efi, "rb") as f:
            efi = f.read()
    if not kernel:
        raise ValueError("kernel image is empty")
    if len(kernel) > 512 * 1024:
        raise ValueError("kernel exceeds the 512 KiB BIOS staging limit")

    fatsz, clusters = fat_size(PART_SECTORS)
    if not (4085 <= clusters <= 65524):
        raise ValueError("cluster count %d is outside FAT16 range" % clusters)

    efi_dir_cluster = 2
    boot_dir_cluster = 3
    xkd_dir_cluster = 4
    next_cluster = 5

    chains = {
        efi_dir_cluster: [EOC],
        boot_dir_cluster: [EOC],
        xkd_dir_cluster: [EOC],
    }

    def alloc_chain(data):
        nonlocal next_cluster
        n = max(1, (len(data) + CLUSTER_SIZE - 1) // CLUSTER_SIZE)
        first = next_cluster
        next_cluster += n
        chain = [first + i + 1 for i in range(n - 1)] + [EOC]
        chains[first] = chain
        return first, n

    efi_cluster = 0
    if efi:
        efi_cluster, _ = alloc_chain(efi)
    kernel_cluster, _ = alloc_chain(kernel)
    long_data = b"long file data\n"
    long_cluster, _ = alloc_chain(long_data)
    if next_cluster > clusters + 2:
        raise ValueError("files do not fit in the FAT16 volume")

    fat = [0] * (clusters + 2)
    fat[0] = 0xFFF8
    fat[1] = 0xFFFF
    for first, chain in chains.items():
        for i, value in enumerate(chain):
            fat[first + i] = value
    fat_bytes = struct.pack("<%dH" % len(fat), *fat)
    if len(fat_bytes) > fatsz * SECTOR:
        raise ValueError("FAT table overflow")
    fat_bytes = fat_bytes.ljust(fatsz * SECTOR, b"\x00")

    root = dirent("EFI", 0x10, efi_dir_cluster, 0)
    efi_dir = dirent(".", 0x10, efi_dir_cluster, 0) + dirent("..", 0x10, 0, 0) \
        + dirent("BOOT", 0x10, boot_dir_cluster, 0) + dirent("XKD", 0x10, xkd_dir_cluster, 0)
    boot_dir = dirent(".", 0x10, boot_dir_cluster, 0) \
        + dirent("..", 0x10, efi_dir_cluster, 0)
    if efi:
        boot_dir += dirent("BOOTX64.EFI", 0x20, efi_cluster, len(efi))
    xkd_dir = dirent(".", 0x10, xkd_dir_cluster, 0) \
        + dirent("..", 0x10, efi_dir_cluster, 0) \
        + dirent("KERNEL.BIN", 0x20, kernel_cluster, len(kernel)) \
        + dirent_long("Long File Name.txt", b"LONGFI~1TXT", 0x20,
                      long_cluster, len(long_data)) \
        + dirent("TMP.TXT", 0x20, 0, 0)

    data = bytearray()
    data += pad_cluster(efi_dir)
    data += pad_cluster(boot_dir)
    data += pad_cluster(xkd_dir)
    if efi:
        data += efi.ljust(((len(efi) + CLUSTER_SIZE - 1) // CLUSTER_SIZE) * CLUSTER_SIZE, b"\x00")
    data += kernel.ljust(((len(kernel) + CLUSTER_SIZE - 1) // CLUSTER_SIZE) * CLUSTER_SIZE, b"\x00")
    data += long_data.ljust(CLUSTER_SIZE, b"\x00")

    data_start_sector = RESERVED + NUM_FATS * fatsz + ROOT_SECTORS
    expected_sectors = PART_SECTORS - data_start_sector
    if len(data) > expected_sectors * SECTOR:
        raise ValueError("data area overflow")

    volume = bytearray()
    volume += make_boot_sector(fatsz)
    volume += fat_bytes * NUM_FATS
    volume += root.ljust(ROOT_SECTORS * SECTOR, b"\x00")
    volume += data
    volume += b"\x00" * (PART_SECTORS * SECTOR - len(volume))

    with open(args.out, "wb") as f:
        f.write(volume)

    kernel_lba = PART_LBA + data_start_sector + (kernel_cluster - 2) * SPC
    kernel_sectors = (len(kernel) + SECTOR - 1) // SECTOR
    with open(args.inc, "w") as f:
        f.write("; Generated by tools/buildImage.py\n")
        f.write("%%define KERNEL_LBA %d\n" % kernel_lba)
        f.write("%%define KERNEL_SECTORS %d\n" % kernel_sectors)
        f.write("%%define KERNEL_SIZE_BYTES %d\n" % len(kernel))
    print("pack: kernel at LBA %d, %d sectors, %d bytes" % (kernel_lba, kernel_sectors, len(kernel)))


def assemble(args):
    with open(args.mbr, "rb") as f:
        mbr = bytearray(f.read())
    with open(args.stage2, "rb") as f:
        stage2 = f.read()
    with open(args.fat, "rb") as f:
        fat = f.read()
    if len(mbr) != SECTOR or mbr[510:512] != b"\x55\xAA":
        raise ValueError("invalid MBR image")
    if len(stage2) > 16 * SECTOR:
        raise ValueError("stage two exceeds 16 sectors")
    if len(fat) != PART_SECTORS * SECTOR:
        raise ValueError("FAT volume has unexpected size")

    struct.pack_into("<I", mbr, 440, 0x584B4431)
    struct.pack_into("<B3sB3sII", mbr, 446, 0, b"\xFE\xFF\xFF", 0x0E,
                     b"\xFE\xFF\xFF", PART_LBA, PART_SECTORS)

    total = (PART_LBA + PART_SECTORS) * SECTOR
    with open(args.out, "wb") as f:
        f.write(mbr)
        f.write(stage2.ljust(16 * SECTOR, b"\x00"))
        f.write(b"\x00" * ((PART_LBA - 1 - 16) * SECTOR))
        f.write(fat)
    print("assemble: wrote %s (%d bytes)" % (args.out, total))


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("pack")
    p.add_argument("--kernel", required=True)
    p.add_argument("--efi")
    p.add_argument("--out", required=True)
    p.add_argument("--inc", required=True)
    p.set_defaults(func=pack)
    a = sub.add_parser("assemble")
    a.add_argument("--fat", required=True)
    a.add_argument("--mbr", required=True)
    a.add_argument("--stage2", required=True)
    a.add_argument("--out", required=True)
    a.set_defaults(func=assemble)
    args = parser.parse_args()
    try:
        args.func(args)
    except ValueError as exc:
        print("buildImage: %s" % exc, file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
