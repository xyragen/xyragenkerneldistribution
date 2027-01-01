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
%define SYS_PIPE                7
%define SYS_PIPE_WRITE          8
%define SYS_PIPE_READ           9
%define SYS_GETTICKS            10
%define SYS_PIPE_CLOSE          11
%define SYS_FORK                12
%define SYS_WAIT                13
%define SYS_OPEN                14
%define SYS_CLOSE               15
%define SYS_READ                16
%define SYS_WRITE_FD            17
%define SYS_EXEC                18
%define SYS_MKDIR               19
%define SYS_UNLINK              20
%define SYS_CAPS                21
%define SYS_BRK                 22
%define SYS_TIME                23
%define SYS_READDIR             24
%define SYS_RENAME              25
%define SYS_SETPGID             26
%define SYS_GETPGID             27
%define SYS_STAT                28
%define SYS_SEEK                29

%define USER_BASE               0x0000008000000000
%define USER_STACK_OFFSET       0x10000
%define USER_STACK_SIZE         0x1000
%define USER_REGION_SIZE        0x20000
%define USER_HEAP_BASE          (USER_BASE + 0x2000)
%define USER_HEAP_MAX           (USER_BASE + 0x8000)
%define USER_STACK_GROW_MIN     (USER_BASE + 0x9000)
%define USER_STACK_BASE         (USER_BASE + USER_STACK_OFFSET)
%define USER_WRITE_MAX          4096
%define USER_PIPE_MAX           512
%define SYS_IO_BUF              1024
%define SYS_IO_MAX              SYS_IO_BUF
%define EXEC_MAX_IMAGE          16384

%define MAX_PROCESSES           32
%define PROC_PID                0
%define PROC_STATE              4
%define PROC_PARENT             8
%define PROC_EXIT               12
%define PROC_ROOT               16
%define PROC_LEVEL              24
%define PROC_OWNSROOT           28
%define PROC_FDS                32
%define PROC_FD_COUNT           8
%define PROC_FD_SIZE            8
%define PROC_CAPS               96
%define PROC_BREAK              104
%define PROC_PGID               112
%define PROC_SIZE               120

%define PROC_STATE_FREE         0
%define PROC_STATE_ALIVE        1
%define PROC_STATE_ZOMBIE       2

%endif
