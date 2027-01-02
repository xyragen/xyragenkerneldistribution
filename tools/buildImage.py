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
import shutil
import struct
import subprocess
import sys
import tempfile

SECTOR = 512
NVME_SECTORS = 8192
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
FAT32_LBA = PART_LBA + PART_SECTORS
FAT32_SECTORS = 70000
FAT32_SPC = 1
FAT32_RESERVED = 32
FAT32_NUM_FATS = 2
FAT32_ROOT_CLUSTER = 2
FAT32_CLUSTER_SIZE = FAT32_SPC * SECTOR
EXT4_LBA = FAT32_LBA + FAT32_SECTORS
EXT4_SECTORS = 16384
EXFAT_LBA = EXT4_LBA + EXT4_SECTORS
EXFAT_SECTORS = 8192
EXFAT_SPC_SHIFT = 1
EXFAT_CLUSTER_SIZE = SECTOR << EXFAT_SPC_SHIFT
EXFAT_FAT_OFFSET = 24
EXFAT_HEAP_OFFSET = 64
EXFAT_CLUSTER_COUNT = (EXFAT_SECTORS - EXFAT_HEAP_OFFSET) >> EXFAT_SPC_SHIFT
EXFAT_FAT_LENGTH = ((EXFAT_CLUSTER_COUNT + 2) * 4 + SECTOR - 1) // SECTOR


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
    raw = long_name.encode("utf-16-le")
    chars = list(struct.unpack("<%dH" % (len(raw) // 2), raw)) + [0]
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


def make_fat32_boot_sector(fatsz):
    bs = bytearray(SECTOR)
    bs[0:3] = b"\xEB\x58\x90"
    bs[3:11] = b"XKDVOL  "
    struct.pack_into(
        "<HBHBHHBHHHII", bs, 11,
        SECTOR, FAT32_SPC, FAT32_RESERVED, FAT32_NUM_FATS, 0,
        0, MEDIA, 0, 63, 255, FAT32_LBA, FAT32_SECTORS)
    struct.pack_into(
        "<IHHIHH", bs, 36, fatsz, 0, 0, FAT32_ROOT_CLUSTER, 1, 6)
    struct.pack_into(
        "<BBBI11s8s", bs, 64, 0x80, 0, 0x29, 0x584B4432,
        b"XKD32      ", b"FAT32   ")
    bs[510:512] = b"\x55\xAA"
    return bytes(bs)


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


def pad_fat32(data):
    n = max(1, (len(data) + FAT32_CLUSTER_SIZE - 1) // FAT32_CLUSTER_SIZE)
    return data.ljust(n * FAT32_CLUSTER_SIZE, b"\x00")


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

    fatsz32 = 1
    while True:
        clusters32 = (FAT32_SECTORS - FAT32_RESERVED - FAT32_NUM_FATS * fatsz32) // FAT32_SPC
        need32 = ((clusters32 + 2) * 4 + SECTOR - 1) // SECTOR
        if need32 <= fatsz32:
            break
        fatsz32 = need32
    if not (65525 <= clusters32 <= 0x0FFFFFF4):
        raise ValueError("FAT32 cluster count %d is out of range" % clusters32)

    subdir32_cluster = 3
    hello32_data = b"fat32 hello\n"
    long32_data = b"long fat32 data\n" * 44
    inner32_data = b"inner file\n"
    unicode32_data = b"unicode file\n"
    chains32 = {
        FAT32_ROOT_CLUSTER: [0x0FFFFFFF],
        subdir32_cluster: [0x0FFFFFFF],
    }
    next32 = 4

    def alloc32(file_data):
        nonlocal next32
        n = max(1, (len(file_data) + FAT32_CLUSTER_SIZE - 1) // FAT32_CLUSTER_SIZE)
        first = next32
        next32 += n
        chain = [first + i + 1 for i in range(n - 1)] + [0x0FFFFFFF]
        chains32[first] = chain
        return first, n

    hello32_cluster, _ = alloc32(hello32_data)
    long32_cluster, _ = alloc32(long32_data)
    inner32_cluster, _ = alloc32(inner32_data)
    unicode32_cluster, _ = alloc32(unicode32_data)
    if next32 > clusters32 + 2:
        raise ValueError("FAT32 files do not fit in the volume")

    fat32 = [0] * (clusters32 + 2)
    fat32[0] = 0x0FFFFFF8
    fat32[1] = 0x0FFFFFFF
    for first, chain in chains32.items():
        for i, value in enumerate(chain):
            fat32[first + i] = value
    fat32_bytes = struct.pack("<%dI" % len(fat32), *fat32)
    if len(fat32_bytes) > fatsz32 * SECTOR:
        raise ValueError("FAT32 table overflow")
    fat32_bytes = fat32_bytes.ljust(fatsz32 * SECTOR, b"\x00")

    root32 = dirent("HELLO.TXT", 0x20, hello32_cluster, len(hello32_data)) \
        + dirent_long("Long Fat32 Name.txt", b"LONGFA~1TXT", 0x20,
                      long32_cluster, len(long32_data)) \
        + dirent("SUB", 0x10, subdir32_cluster, 0) \
        + dirent("TMP.TXT", 0x20, 0, 0) \
        + dirent_long("Caf\u00e9 \u65e5\u672c.txt", b"CAF~1   TXT", 0x20,
                      unicode32_cluster, len(unicode32_data))
    sub32 = dirent(".", 0x10, subdir32_cluster, 0) \
        + dirent("..", 0x10, 0, 0) \
        + dirent("INNER.TXT", 0x20, inner32_cluster, len(inner32_data))
    data32 = root32.ljust(FAT32_CLUSTER_SIZE, b"\x00")
    data32 += sub32.ljust(FAT32_CLUSTER_SIZE, b"\x00")
    data32 += pad_fat32(hello32_data)
    data32 += pad_fat32(long32_data)
    data32 += pad_fat32(inner32_data)
    data32 += pad_fat32(unicode32_data)

    volume32 = bytearray()
    volume32 += make_fat32_boot_sector(fatsz32)
    volume32 += b"\x00" * ((FAT32_RESERVED - 1) * SECTOR)
    volume32 += fat32_bytes * FAT32_NUM_FATS
    volume32 += data32
    if len(volume32) > FAT32_SECTORS * SECTOR:
        raise ValueError("FAT32 volume overflow")
    volume32 += b"\x00" * (FAT32_SECTORS * SECTOR - len(volume32))

    with open(args.out, "wb") as f:
        f.write(volume)
        f.write(volume32)

    kernel_lba = PART_LBA + data_start_sector + (kernel_cluster - 2) * SPC
    kernel_sectors = (len(kernel) + SECTOR - 1) // SECTOR
    with open(args.inc, "w") as f:
        f.write("; Generated by tools/buildImage.py\n")
        f.write("%%define KERNEL_LBA %d\n" % kernel_lba)
        f.write("%%define KERNEL_SECTORS %d\n" % kernel_sectors)
        f.write("%%define KERNEL_SIZE_BYTES %d\n" % len(kernel))
    print("pack: kernel at LBA %d, %d sectors, %d bytes" % (kernel_lba, kernel_sectors, len(kernel)))


def exfat_set_checksum(data):
    total = 0
    for byte in data:
        total = (((total & 1) << 15) + (total >> 1) + byte) & 0xFFFF
    return total


def exfat_boot_checksum(data):
    total = 0
    for byte in data:
        total = (((total & 1) << 31) + (total >> 1) + byte) & 0xFFFFFFFF
    return total


def exfat_name_hash(name):
    raw = name.encode("utf-16-le")
    units = list(struct.unpack("<%dH" % (len(raw) // 2), raw))
    total = 0
    for unit in units:
        if 0x61 <= unit <= 0x7A:
            unit -= 0x20
        total = (((total & 1) << 15) + (total >> 1) + (unit & 0xFF)) & 0xFFFF
        total = (((total & 1) << 15) + (total >> 1) + ((unit >> 8) & 0xFF)) & 0xFFFF
    return total


def exfat_label(name):
    entry = bytearray(32)
    entry[0] = 0x83
    raw = name.encode("utf-16-le")[:22]
    entry[2:2 + len(raw)] = raw
    return bytes(entry)


def exfat_entry_set(name, attributes, first_cluster, data_length, no_fat_chain=False):
    raw = name.encode("utf-16-le")
    units = list(struct.unpack("<%dH" % (len(raw) // 2), raw))
    name_len = len(units)
    name_entries = (name_len + 14) // 15
    secondary_count = 1 + name_entries
    primary = bytearray(32)
    primary[0] = 0x85
    primary[1] = secondary_count
    struct.pack_into("<H", primary, 4, attributes)
    stream = bytearray(32)
    stream[0] = 0xC0
    stream[1] = 0x01 | (0x02 if no_fat_chain else 0)
    stream[3] = name_len
    struct.pack_into("<H", stream, 4, exfat_name_hash(name))
    struct.pack_into("<Q", stream, 8, data_length)
    struct.pack_into("<I", stream, 20, first_cluster)
    struct.pack_into("<Q", stream, 24, data_length)
    padded = units + [0] * (name_entries * 15 - name_len)
    names = b""
    for i in range(0, len(padded), 15):
        entry = bytearray(32)
        entry[0] = 0xC1
        struct.pack_into("<15H", entry, 2, *padded[i:i + 15])
        names += bytes(entry)
    entry_set = bytearray(bytes(primary) + bytes(stream) + names)
    struct.pack_into("<H", entry_set, 2, exfat_set_checksum(entry_set))
    return bytes(entry_set)


def exfat_boot_sector():
    bs = bytearray(SECTOR)
    bs[0:3] = b"\xEB\x76\x90"
    bs[3:11] = b"EXFAT   "
    struct.pack_into(
        "<QQIIIIIIHHBBBBB", bs, 64,
        0, EXFAT_SECTORS, EXFAT_FAT_OFFSET, EXFAT_FAT_LENGTH,
        EXFAT_HEAP_OFFSET, EXFAT_CLUSTER_COUNT, 2, 0x584B4433,
        0x0100, 0, 9, EXFAT_SPC_SHIFT, 1, 0x80, 0xFF)
    bs[510:512] = b"\x55\xAA"
    return bytes(bs)


def exfat_volume():
    cluster_size = EXFAT_CLUSTER_SIZE

    def pad(data):
        if not data:
            return b""
        n = (len(data) + cluster_size - 1) // cluster_size
        return data.ljust(n * cluster_size, b"\x00")

    hello = b"exfat hello\n"
    long_data = b"long exfat data\n"
    unicode_data = b"unicode exfat\n"
    inner = b"inner exfat\n"
    contig = bytes((i * 7 + 3) & 0xFF for i in range(3000))
    frag = bytes((i * 5 + 7) & 0xFF for i in range(4096))
    root = exfat_label("XKDEXFAT")
    root += exfat_entry_set("HELLO.TXT", 0x20, 4, len(hello))
    root += exfat_entry_set("Long exFAT Name.txt", 0x20, 5, len(long_data))
    root += exfat_entry_set("Caf\u00e9.txt", 0x20, 6, len(unicode_data))
    root += exfat_entry_set("SUB", 0x10, 3, 0)
    root += exfat_entry_set("CONTIG.BIN", 0x20, 8, len(contig), no_fat_chain=True)
    root += exfat_entry_set("FRAG.BIN", 0x20, 12, len(frag))
    root += exfat_entry_set("EMPTY.TXT", 0x20, 0, 0)
    sub = exfat_entry_set("INNER.TXT", 0x20, 7, len(inner))
    if len(root) > cluster_size or len(sub) > cluster_size:
        raise ValueError("exFAT directories do not fit one cluster")
    clusters = {
        2: root.ljust(cluster_size, b"\x00"),
        3: sub.ljust(cluster_size, b"\x00"),
        4: pad(hello),
        5: pad(long_data),
        6: pad(unicode_data),
        7: pad(inner),
    }
    contig_padded = pad(contig)
    for i in range(len(contig_padded) // cluster_size):
        clusters[8 + i] = contig_padded[i * cluster_size:(i + 1) * cluster_size]
    frag_padded = pad(frag)
    for idx, cluster in enumerate((12, 14, 16, 18)):
        clusters[cluster] = frag_padded[idx * cluster_size:(idx + 1) * cluster_size]
    fat = [0] * (EXFAT_CLUSTER_COUNT + 2)
    fat[0] = 0xFFFFFFF8
    fat[1] = 0xFFFFFFFF
    fat[12] = 14
    fat[14] = 16
    fat[16] = 18
    fat[18] = 0xFFFFFFFF
    fat_bytes = struct.pack("<%dI" % len(fat), *fat)
    if len(fat_bytes) > EXFAT_FAT_LENGTH * SECTOR:
        raise ValueError("exFAT FAT table overflow")
    fat_bytes = fat_bytes.ljust(EXFAT_FAT_LENGTH * SECTOR, b"\x00")
    first11 = exfat_boot_sector() + b"\x00" * (10 * SECTOR)
    checksum = exfat_boot_checksum(first11)
    boot_region = first11 + struct.pack("<I", checksum) * (SECTOR // 4)
    vol = bytearray(EXFAT_SECTORS * SECTOR)
    vol[0:12 * SECTOR] = boot_region
    vol[12 * SECTOR:24 * SECTOR] = boot_region
    off = EXFAT_FAT_OFFSET * SECTOR
    vol[off:off + len(fat_bytes)] = fat_bytes
    for cluster, data in clusters.items():
        lba = EXFAT_HEAP_OFFSET + (cluster - 2) * (1 << EXFAT_SPC_SHIFT)
        off = lba * SECTOR
        vol[off:off + len(data)] = data
    return bytes(vol)


def exfat(args):
    vol = exfat_volume()
    with open(args.out, "wb") as f:
        f.write(vol)
    print("exfat: wrote %s (%d bytes)" % (args.out, len(vol)))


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
    if len(fat) != (PART_SECTORS + FAT32_SECTORS) * SECTOR:
        raise ValueError("FAT volume has unexpected size")

    struct.pack_into("<I", mbr, 440, 0x584B4431)
    struct.pack_into("<B3sB3sII", mbr, 446, 0, b"\xFE\xFF\xFF", 0x0E,
                     b"\xFE\xFF\xFF", PART_LBA, PART_SECTORS)
    struct.pack_into("<B3sB3sII", mbr, 462, 0, b"\xFE\xFF\xFF", 0x0C,
                     b"\xFE\xFF\xFF", FAT32_LBA, FAT32_SECTORS)
    ext4 = b""
    if args.ext4:
        with open(args.ext4, "rb") as f:
            ext4 = f.read()
        if len(ext4) != EXT4_SECTORS * SECTOR:
            raise ValueError("ext4 image has unexpected size")
        struct.pack_into("<B3sB3sII", mbr, 478, 0, b"\xFE\xFF\xFF", 0x83,
                         b"\xFE\xFF\xFF", EXT4_LBA, EXT4_SECTORS)
    exfat = b""
    if args.exfat:
        with open(args.exfat, "rb") as f:
            exfat = f.read()
        if len(exfat) != EXFAT_SECTORS * SECTOR:
            raise ValueError("exFAT image has unexpected size")
        struct.pack_into("<B3sB3sII", mbr, 494, 0, b"\xFE\xFF\xFF", 0x07,
                         b"\xFE\xFF\xFF", EXFAT_LBA, EXFAT_SECTORS)

    total = (FAT32_LBA + FAT32_SECTORS) * SECTOR + len(ext4) + len(exfat)
    with open(args.out, "wb") as f:
        f.write(mbr)
        f.write(stage2.ljust(16 * SECTOR, b"\x00"))
        f.write(b"\x00" * ((PART_LBA - 1 - 16) * SECTOR))
        f.write(fat)
        f.write(ext4)
        f.write(exfat)
    print("assemble: wrote %s (%d bytes)" % (args.out, total))


def nvme(args):
    image = bytearray(NVME_SECTORS * SECTOR)
    image[0:8] = b"XKDNVME1"
    with open(args.out, "wb") as f:
        f.write(image)
    print("nvme: wrote %s (%d bytes)" % (args.out, len(image)))


def run_ext4_tool(cmd, env=None, cwd=None):
    result = subprocess.run(cmd, env=env, cwd=cwd, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)
    if result.returncode != 0:
        raise ValueError("%s failed: %s" % (cmd[0], result.stdout.strip()[:400]))
    return result.stdout


def ext4(args):
    for tool in ("mke2fs", "debugfs"):
        if shutil.which(tool) is None:
            raise ValueError("%s not found; install e2fsprogs" % tool)
    tmp = tempfile.mkdtemp(prefix="xkd-ext4-")
    try:
        host = {
            "host_hello": b"ext4 hello\n",
            "host_long": b"long ext4 data\n",
            "host_uni": b"unicode ext4\n",
            "host_big": bytes((i * 7 + 3) & 0xFF for i in range(20000)),
            "host_frag": bytes((i * 3 + 1) & 0xFF for i in range(65536)),
            "host_empty": b"",
        }
        for name, data in host.items():
            with open(os.path.join(tmp, name), "wb") as f:
                f.write(data)
        cmds = [
            "mkdir SUB",
            "mkdir MANY",
            "write host_hello HELLO.TXT",
            "write host_long \"A Long Ext4 File Name.txt\"",
            "write host_uni SUB/INNER.TXT",
            "write host_hello SUB/DEEP.TXT",
            "write host_uni Caf\u00e9.txt",
            "write host_big BIG.BIN",
        ]
        for i in range(400):
            cmds.append("write host_empty MANY/F%03d.TXT" % i)
        cmds += [
            "write host_frag FRAG.BIN",
            "punch FRAG.BIN 2 3",
            "punch FRAG.BIN 5 5",
            "punch FRAG.BIN 7 8",
            "punch FRAG.BIN 10 10",
        ]
        cmd_path = os.path.join(tmp, "cmds.txt")
        with open(cmd_path, "w", encoding="utf-8") as f:
            f.write("\n".join(cmds) + "\n")
        image_path = os.path.abspath(args.out)
        with open(image_path, "wb") as f:
            f.write(b"\x00" * (EXT4_SECTORS * SECTOR))
        env = dict(os.environ, E2FSPROGS_FAKE_TIME="1700000000")
        run_ext4_tool([
            "mke2fs", "-q", "-F", "-t", "ext4", "-b", "4096", "-I", "256",
            "-N", "2048", "-U", "11111111-2222-3333-4444-555555555555",
            "-O", "^has_journal,^metadata_csum,^64bit,^dir_index,^flex_bg," +
            "^resize_inode,^orphan_file,^metadata_csum_seed,^quota,^project",
            image_path, str(EXT4_SECTORS * SECTOR // 4096),
        ], env)
        result = run_ext4_tool(["debugfs", "-w", "-f", cmd_path, image_path],
                               env, cwd=tmp)
        if "not found" in result.lower() or "error" in result.lower():
            raise ValueError("debugfs reported an error: %s" % result.strip()[:400])
        print("ext4: wrote %s (%d bytes)" % (args.out, EXT4_SECTORS * SECTOR))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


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
    a.add_argument("--ext4")
    a.add_argument("--exfat")
    a.add_argument("--out", required=True)
    a.set_defaults(func=assemble)
    n = sub.add_parser("nvme")
    n.add_argument("--out", required=True)
    n.set_defaults(func=nvme)
    e = sub.add_parser("ext4")
    e.add_argument("--out", required=True)
    e.set_defaults(func=ext4)
    x = sub.add_parser("exfat")
    x.add_argument("--out", required=True)
    x.set_defaults(func=exfat)
    args = parser.parse_args()
    try:
        args.func(args)
    except ValueError as exc:
        print("buildImage: %s" % exc, file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
