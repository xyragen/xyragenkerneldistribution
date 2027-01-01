; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; PCI configuration space constants and device registry layout.

%ifndef PCI_INC
%define PCI_INC

%define PCI_CONFIG_ADDRESS      0xCF8
%define PCI_CONFIG_DATA         0xCFC
%define PCI_VENDOR_NONE         0xFFFF
%define PCI_HEADER_MULTIFUNC    0x00800000

%define PCI_REG_MAX             64
%define PCI_DEV_STRIDE          32
%define PCI_DEV_BUS             0
%define PCI_DEV_SLOT            4
%define PCI_DEV_FUNC            8
%define PCI_DEV_IDS             12
%define PCI_DEV_CLASS           16
%define PCI_DEV_DRIVER          20
%define PCI_DEV_BAR0            24
%define PCI_DEV_IRQ             28

%define PCI_DRV_NONE            0
%define PCI_DRV_AHCI            1
%define PCI_DRV_NVME            2

%define PCI_CLASS_AHCI          0x010601
%define PCI_CLASS_NVME          0x010802

%endif
