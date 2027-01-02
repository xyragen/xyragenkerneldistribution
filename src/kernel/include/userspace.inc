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
%define SYS_PIPE2               30
%define SYS_UNAME               31
%define SYS_GETPPID             32
%define SYS_SETSID              33
%define SYS_GETSID              34
%define SYS_CHDIR               35
%define SYS_GETCWD              36
%define SYS_CHMOD               37
%define SYS_CHOWN               38
%define SYS_UMASK               39
%define SYS_GETUID              40
%define SYS_GETGID              41
%define SYS_SETUID              42
%define SYS_SETGID              43
%define SYS_KILL                44
%define SYS_EXECVE              45
%define SYS_DUP                 46
%define SYS_DUP2                47
%define SYS_SIGACTION           48
%define SYS_SIGMASK             49
%define SYS_SIGRETURN           50

%define SIGKILL                 9
%define SIGTERM                 15
%define SIG_DFL                 0
%define SIG_IGN                 1
%define SIG_BLOCK               1
%define SIG_UNBLOCK             2
%define SIG_SETMASK             3

; File descriptor entry: low dword is a packed vfs id, or a special
; descriptor marked by FD_SPECIAL. Special descriptors hold a console kind
; (0 stdin, 1 console output) or a pipe id with the write end flag.
%define FD_SPECIAL              0x80000000
%define FD_PIPE                 0x40000000
%define FD_PIPE_WRITE           0x20000000
%define FD_CONSOLE              0x10000000
%define FD_KIND_MASK            0xFF
%define FD_ID_MASK              0x00FF00FF

; Wait status encoding. Bits 8 to 15 hold an exit status and bits 0 to 6
; hold a terminating signal.
%define WAIT_EXIT_MASK          0xFF00
%define WAIT_TERM_MASK          0x7F
%define WAIT_EXITED             0
%define WAIT_SIGNALED           1

%define USER_BASE               0x0000008000000000
%define USER_STACK_OFFSET       0x10000
%define USER_STACK_SIZE         0x1000
%define USER_REGION_SIZE        0x20000
%define USER_HEAP_BASE          (USER_BASE + 0x6000)
%define USER_HEAP_MAX           (USER_BASE + 0xA000)
%define USER_STACK_GROW_MIN     (USER_BASE + 0xB000)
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
%define PROC_SID                116
%define PROC_CWD                120
%define PROC_CWD_SIZE           48
%define PROC_CWDLEN             168
%define PROC_UID                172
%define PROC_GID                176
%define PROC_UMASK              180
%define PROC_PENDING            184
%define PROC_FDFLAGS            192
%define PROC_SIGMASK            200
%define PROC_SIGHAND            208
%define PROC_SIGREST            464
%define PROC_SIZE               720

; Open file description: shared offset and reference count. Descriptor
; entries store the index of their open file description in the second
; dword, so dup, dup2 and fork share one offset.
%define MAX_OFDS                256
%define OFD_SIZE                8
%define OFD_OFFSET              0
%define OFD_REFS                4

; Per-descriptor flags byte: access mode plus O_APPEND.
%define FD_FL_READ              1
%define FD_FL_WRITE             2
%define FD_FL_APPEND            4

%define UTS_FIELD_SIZE          65
%define UTS_SIZE                (6 * UTS_FIELD_SIZE)

%define PROC_STATE_FREE         0
%define PROC_STATE_ALIVE        1
%define PROC_STATE_ZOMBIE       2

%endif
