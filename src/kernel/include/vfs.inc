; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Virtual filesystem constants, mount record layout and ops table layout.

%ifndef VFS_INC
%define VFS_INC

%define O_CREATE        1
%define O_TRUNC         2
%define O_WRONLY        0x100
%define O_RDWR          0x200
%define O_APPEND        0x004
%define O_ACCMODE       0x300
%define O_FLAG_MASK     (O_CREATE | O_TRUNC | O_WRONLY | O_RDWR | O_APPEND)

; Permission bits and default creation modes.
%define S_IRUSR         0x100
%define S_IWUSR         0x80
%define S_IXUSR         0x40
%define S_IRGRP         0x20
%define S_IWGRP         0x10
%define S_IXGRP         0x08
%define S_IROTH         0x04
%define S_IWOTH         0x02
%define S_IXOTH         0x01
%define MODE_FILE       0x1A4
%define MODE_DIR        0x1ED
%define MODE_FILE_MASK  0x1B6
%define MODE_DIR_MASK   0x1FF
%define MODE_PERM_MASK  0x1FF

; Stat record: type, size, mode, uid, gid, reserved.
%define STAT_SIZE       24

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
%define OPS_CHMOD    112
%define OPS_CHOWN    120

%endif
