; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; User-space C ABI constants for libxkd. The wrappers use standard POSIX
; flag values and convert them to the kernel system call flags.

%ifndef LIBXKD_INC
%define LIBXKD_INC

%define XKD_O_RDONLY    0
%define XKD_O_WRONLY    1
%define XKD_O_RDWR      2
%define XKD_O_CREAT     0x40
%define XKD_O_TRUNC     0x200
%define XKD_O_APPEND    0x400

%define XKD_SEEK_SET    0

%define XKD_SIG_BLOCK   0
%define XKD_SIG_UNBLOCK 1
%define XKD_SIG_SETMASK 2

%define XKD_TICKS_PER_SEC 1000
%define XKD_PATH_MAX     48

%endif
