; Copyright (C) 2026 Xyragen
; SPDX-License-Identifier: GPL-3.0-or-later

; User address space and system call constants.

%ifndef USERSPACE_INC
%define USERSPACE_INC

%define SYS_WRITE               1
%define SYS_EXIT                2
%define SYS_GETPID              3
%define SYS_YIELD               4
%define SYS_HWID                5
%define SYS_SLEEP               6

%define USER_BASE_4             0x0000008000000000
%define USER_BASE_5             0x0001000000000000
%define USER_STACK_OFFSET       0x10000
%define USER_STACK_SIZE         0x1000
%define USER_REGION_SIZE        0x20000
%define USER_WRITE_MAX          4096

%endif
