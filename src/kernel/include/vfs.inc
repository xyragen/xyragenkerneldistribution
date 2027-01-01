; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; Virtual filesystem constants.

%ifndef VFS_INC
%define VFS_INC

%define O_CREATE        1
%define O_TRUNC         2
%define O_FLAG_MASK     (O_CREATE | O_TRUNC)

%define RAMFS_MAX_FILES 16
%define RAMFS_NAME_MAX  48
%define RAMFS_FILE_MAX  8192

%endif
