; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Virtual filesystem constants, mount record layout and ops table layout.

%ifndef VFS_INC
%define VFS_INC

%define O_CREATE        1
%define O_TRUNC         2
%define O_FLAG_MASK     (O_CREATE | O_TRUNC)

%define RAMFS_MAX_FILES 16
%define RAMFS_NAME_MAX  48
%define RAMFS_FILE_MAX  8192

; One ramfs instance per mount slot.
%define VFS_MAX_MOUNTS  4
%define RAMFS_INSTANCES VFS_MAX_MOUNTS
%define VFS_FS_RAMFS    1

; Node id: raw id in bits 0..15, mount slot in bits 16..19.
; Packed descriptor word: raw id in bits 0..7, mount slot in bits 8..15 and
; the 16 bit generation in bits 16..31.
%define VFS_NODE_SLOT_SHIFT 16

; Mount record, 80 bytes per slot.
%define MNT_PATH    0
%define MNT_PATHLEN 48
%define MNT_USED    52
%define MNT_SLOT    56
%define MNT_OPS     64
%define MNT_CTX     72
%define MNT_STRIDE  80

; Filesystem ops table, pointer per entry. Context is selected before a call
; and the relative path is passed without a leading slash.
%define OPS_FIND     0
%define OPS_CREATE   8
%define OPS_MKDIR    16
%define OPS_UNLINK   24
%define OPS_READDIR  32
%define OPS_RENAME   40
%define OPS_TRUNCATE 48
%define OPS_READ     56
%define OPS_WRITE    64
%define OPS_SIZE     72
%define OPS_TYPE     80
%define OPS_STAT     88
%define OPS_PACKID   96
%define OPS_CHECKFD  104

%endif
