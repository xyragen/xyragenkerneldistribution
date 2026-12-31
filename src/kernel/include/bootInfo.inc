; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Shared boot information block layout and early memory map constants.

%ifndef BOOTINFO_INC
%define BOOTINFO_INC

%define BOOTINFO_ADDR           0x500
%define BOOTINFO_SIZE           128
%define BOOTINFO_MAGIC          0x544F4F4231444B58  ; "XKD1BOOT"
%define BOOTINFO_VERSION        1

%define BOOTINFO_OFF_MAGIC      0
%define BOOTINFO_OFF_VERSION    8
%define BOOTINFO_OFF_MEMMAPCOUNT 12
%define BOOTINFO_OFF_MEMMAPADDR 16
%define BOOTINFO_OFF_MEMMAPENTSIZE 24
%define BOOTINFO_OFF_FLAGS      28
%define BOOTINFO_OFF_KERNELBASE 32
%define BOOTINFO_OFF_KERNELSIZE 40
%define BOOTINFO_OFF_ACPIRSDP   48
%define BOOTINFO_OFF_BOOTDRIVE  56
%define BOOTINFO_OFF_KERNELENTRY 64
%define BOOTINFO_OFF_LOADERNAME 72

%define E820_ADDR               0x1000
%define E820_ENTRY_SIZE         24
%define E820_MAX_ENTRIES        120

%define E820_TYPE_USABLE        1
%define E820_TYPE_RESERVED      2
%define E820_TYPE_ACPI_RECLAIM  3
%define E820_TYPE_ACPI_NVS      4
%define E820_TYPE_BAD           5

%endif
